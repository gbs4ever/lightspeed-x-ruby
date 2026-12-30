# frozen_string_literal: true

# Exercises resources through the full Faraday stack (HTTP stubbed by WebMock),
# so paths, middleware and retries are tested together.
RSpec.describe 'Requests through the full connection' do
  let(:base) { 'https://main.retail.lightspeed.app/api' }
  let(:other_base) { 'https://other.retail.lightspeed.app/api' }

  def configure(**options)
    Lightspeed.configure do |c|
      c.domain_prefix = 'main'
      c.access_token = 'main_token'
      options.each { |key, value| c[key] = value }
    end
  end

  def other_connection(**options)
    Lightspeed::Connection.build(
      Lightspeed::Config.new(domain_prefix: 'other', access_token: 'other_token', **options)
    )
  end

  around do |example|
    saved = %i[@config @api].to_h { |name| [name, Lightspeed.instance_variable_get(name)] }
    example.run
    saved.each { |name, value| Lightspeed.instance_variable_set(name, value) }
  end

  before { configure }

  describe 'errors' do
    it 'raises UnprocessableEntity on a 422 instead of returning the error body' do
      stub_request(:post, "#{base}/2.0/products").to_return(status: 422, body: '{"error":"Invalid","message":"name is required"}')

      expect { Lightspeed::Product.create(name: '') }.to raise_error(Lightspeed::UnprocessableEntity) { |e|
        expect(e).to be_a(Lightspeed::HttpError)
        expect(e.message).to eq('Invalid: name is required')
        expect(e.response_headers).to include(error: 'Invalid', message: 'name is required')
      }
    end

    {
      '{"error":"Not found"}' => 'Not found',
      '{"errors":{"name":["is required","is too short"]}}' => 'name: is required, is too short',
      '{"error":"Invalid","fields":{"name":"Already exists"}}' => 'Invalid: name: Already exists',
      '{"errors":["first","second"]}' => 'first, second',
      '{"errors":[{"message":"bad sku"}]}' => 'bad sku',
      '["first","second"]' => '["first","second"]',
      '{"code":7}' => '{"code":7}',
      '<html>Oops</html>' => '<html>Oops</html>',
      '' => 'Lightspeed::BadRequest'
    }.each do |body, message|
      it "turns the error body #{body.inspect} into a readable message" do
        stub_request(:get, "#{base}/2.0/products").to_return(status: 400, body: body)
        expect { Lightspeed::Product.all }.to raise_error(Lightspeed::BadRequest) { |e| expect(e.message).to eq(message) }
      end
    end

    [Faraday::TimeoutError, Faraday::ConnectionFailed, Faraday::SSLError].each do |error|
      it "raises ConnectionError for #{error}, without resending" do
        request = stub_request(:post, "#{base}/2.0/products").to_raise(error.new('went wrong'))

        expect { Lightspeed::Product.create(name: 'x') }.to raise_error(Lightspeed::ConnectionError) { |e|
          expect(e).to be_a(Lightspeed::HttpError)
          expect(e.message).to include('went wrong')
          expect(e.response_headers[:error]).to eq(error.name)
          expect(e.cause).to be_a(error)
        }
        expect(request).to have_been_made.once
      end
    end
  end

  describe 'custom connections' do
    it 'uses the given connection for every page' do
      pages = stub_request(:get, %r{\A#{other_base}/2\.0/products}).to_return(
        { body: '{"data":[{"id":1}],"version":{"max":1}}' },
        { body: '{"data":[{"id":2}],"version":{"max":2}}' },
        { body: '{"data":[]}' }
      )

      expect(Lightspeed::Product.auto_paginate_v2(connection: other_connection)).to eq([{ id: 1 }, { id: 2 }])
      expect(pages).to have_been_made.times(3)
    end

    it "does not modify the caller's params" do
      stub_request(:get, "#{other_base}/2.0/products").to_return(body: '{"data":[]}')
      params = { connection: other_connection }.freeze

      expect { Lightspeed::Product.all(params) }.not_to raise_error
    end
  end

  describe 'retries' do
    it 'does not resend a POST after a 503, because it may already have been processed' do
      request = stub_request(:post, "#{base}/register_sales").to_return(status: 503, body: '{}')

      expect { Lightspeed::Sale.create(total: 1) }.to raise_error(Lightspeed::ServiceUnavailable)
      expect(request).to have_been_made.once
    end

    it 'resends a POST after a 429, because it was rejected' do
      request = stub_request(:post, "#{base}/register_sales")
                .with(body: '{"total":1}')
                .to_return({ status: 429, body: '{}' }, { status: 200, body: '{"id":1}' })

      expect(Lightspeed::Sale.create(total: 1)).to eq(id: 1)
      expect(request).to have_been_made.twice
    end
  end

  describe 'Retry-After' do
    def rate_limited(value)
      allow_any_instance_of(Faraday::Retry::Middleware).to receive(:sleep)
      stub_request(:get, "#{base}/2.0/products").to_return(status: 429, headers: { 'Retry-After' => value }, body: '{}')
      Lightspeed::Product.all
    rescue Lightspeed::TooManyRequests => e
      e.response_headers[:retry_after]
    end

    it 'is available in seconds on the error' do
      expect(rate_limited('30')).to eq(30)
      expect(rate_limited((Time.now + 60).httpdate)).to be_between(58, 60)
      expect(rate_limited((Time.now - 60).httpdate)).to eq(0)
      expect(rate_limited('soon')).to be_nil
    end

    it 'is waited for once per retry' do
      waits = []
      allow_any_instance_of(Faraday::Retry::Middleware).to receive(:sleep) { |_, seconds| waits << seconds }
      expect(Lightspeed::Connection).not_to receive(:sleep)
      stub_request(:get, "#{base}/2.0/products")
        .to_return({ status: 429, headers: { 'Retry-After' => '30' }, body: '{}' }, { body: '{"data":[]}' })

      Lightspeed::Product.all
      expect(waits).to eq([30.0])
    end
  end

  describe "without require 'vend'" do
    it 'creates a webhook with an encoded payload' do
      data = { url: 'https://example.com/hook?a=1&b=2+3', type: 'product.update' }
      request = stub_request(:post, "#{base}/webhooks")
                .with { |req| JSON.parse(URI.decode_www_form(req.body).to_h['data'], symbolize_names: true) == data }
                .to_return(body: '{"id":1}')

      expect(Lightspeed::Webhook.create(data: data)).to eq(id: 1)
      expect(request).to have_been_made.once
    end

    it 'updates a webhook' do
      stub_request(:put, "#{base}/webhooks/1").to_return(body: '{"id":1}')
      expect(Lightspeed::Webhook.update(1, data: { active: true })).to eq(id: 1)
    end

    it 'uploads a product image' do
      stub_request(:post, "#{base}/2.0/products/1/actions/image_upload").to_return(body: '{"data":{}}')
      expect(Lightspeed::Product.image_upload(1, image: 'x')).to eq(data: {})
    end
  end

  describe 'config.api_version' do
    def stub_ok(method, url)
      stub_request(method, url).to_return(body: '{"data":[]}')
    end

    it 'defaults to 2.0' do
      request = stub_ok(:get, "#{base}/2.0/products/abc")
      Lightspeed::Product.find('abc')
      expect(request).to have_been_made
    end

    [nil, '', ' '].each do |blank|
      it "treats #{blank.inspect} as not set" do
        configure(api_version: blank)
        requests = [stub_ok(:get, "#{base}/2.0/products"), stub_ok(:get, "#{base}/2.0/products/1")]
        Lightspeed::Product.all
        Lightspeed::Product.get(Lightspeed::Product.path.build(1))
        expect(requests).to all(have_been_made.once)
      end
    end

    it "falls back to the global version when a custom connection's is blank" do
      configure(api_version: '2026-07')
      request = stub_ok(:get, "#{other_base}/2026-07/products")
      Lightspeed::Product.all(connection: other_connection(api_version: ''))
      expect(request).to have_been_made
    end

    context 'when set to a dated version' do
      before { configure(api_version: '2026-07') }

      it 'is used by all the standard actions' do
        requests = [
          stub_ok(:get, "#{base}/2026-07/customers"),
          stub_ok(:get, "#{base}/2026-07/customers/1"),
          stub_ok(:post, "#{base}/2026-07/customers"),
          stub_ok(:put, "#{base}/2026-07/customers/1"),
          stub_ok(:delete, "#{base}/2026-07/customers/1")
        ]
        Lightspeed::Customer.all
        Lightspeed::Customer.find(1)
        Lightspeed::Customer.create(name: 'x')
        Lightspeed::Customer.update(1, name: 'x')
        Lightspeed::Customer.destroy(1)
        expect(requests).to all(have_been_made.once)
      end

      it 'is used by paths built by the caller' do
        requests = [stub_ok(:put, "#{base}/2026-07/products/1"), stub_ok(:get, "#{base}/2026-07/products")]
        Lightspeed::Product.put(Lightspeed::Product.path.build(1), name: 'x')
        Lightspeed::Product.get(Lightspeed::Product.path)
        expect(requests).to all(have_been_made.once)
      end

      it 'is used when paginating' do
        request = stub_ok(:get, "#{base}/2026-07/products")
        Lightspeed::Product.auto_paginate_v2
        expect(request).to have_been_made
      end

      it 'leaves 0.9 resources and fixed-path methods alone' do
        requests = [
          stub_ok(:get, "#{base}/webhooks"),
          stub_ok(:post, "#{base}/register_sales"),
          stub_ok(:get, "#{base}/2.0/products/1/inventory")
        ]
        Lightspeed::Webhook.all
        Lightspeed::Sale.create(total: 1)
        Lightspeed::Product.inventory(1)
        expect(requests).to all(have_been_made.once)
      end

      it 'also applies to custom connections that do not set their own' do
        request = stub_ok(:get, "#{other_base}/2026-07/products")
        Lightspeed::Product.all(connection: other_connection)
        expect(request).to have_been_made
      end

      it "prefers the custom connection's own version" do
        request = stub_ok(:get, "#{other_base}/2026-10/products")
        Lightspeed::Product.all(connection: other_connection(api_version: '2026-10'))
        expect(request).to have_been_made
      end
    end

    it 'honours a dated version declared on a resource' do
      configure(api_version: '2026-07')
      klass = Class.new { include Lightspeed::ResourceActions.new(api_version: '2026-10', uri: 'things') }
      request = stub_ok(:get, "#{base}/2026-10/things")
      klass.all
      expect(request).to have_been_made
    end
  end
end
