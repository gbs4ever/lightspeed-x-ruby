# Lightspeed Retail Ruby

A Ruby client for the [Lightspeed Retail (X-Series, formerly Vend) API](https://x-series-api.lightspeedhq.com/).

[![RSpec](https://github.com/gbs4ever/lightspeed-x-ruby/actions/workflows/rspec.yml/badge.svg?branch=master)](https://github.com/gbs4ever/lightspeed-x-ruby/actions/workflows/rspec.yml)
[![Ruby Version](https://img.shields.io/badge/ruby-%3E%3D%203.0.0-ruby.svg)](https://www.ruby-lang.org)

> **This is a fork.** The original gem, [Vend Ruby v2](https://github.com/coaxsoft/vend-ruby-v2), was created by **Yurkiv Misha**, and this library is built on that work.
>
> See [Credits](#credits).

<br>

## Installation

The gem is not on RubyGems, so install it from GitHub. Add this to your Gemfile, then run `bundle install`:

```ruby
gem 'lightspeed-retail-ruby', github: 'gbs4ever/lightspeed-x-ruby', require: 'lightspeed'
```

Moving from `vend-ruby-v2`? See the [migration guide](MIGRATION.md).

Upgrading from an earlier version? See the [changelog](CHANGELOG.md).

<br>

## Quick start

```ruby
Lightspeed.configure do |config|
  config.domain_prefix = ENV['LIGHTSPEED_DOMAIN_PREFIX'] # "your-store" in your-store.retail.lightspeed.app
  config.access_token  = ENV['LIGHTSPEED_ACCESS_TOKEN']
  config.api_version   = '2026-07'                       # default: 2.0
end

Lightspeed::Product.all                       # first page: { data: [...], version: { min:, max: } }
Lightspeed::Product.find('product-id')        # { data: { id:, name:, ... } }

Lightspeed::Customer.create(first_name: 'Ada')
Lightspeed::Customer.update('customer-id', phone: '555-0100')
Lightspeed::Customer.destroy('customer-id')
```

Responses are hashes with symbol keys.

Every resource is in [lib/lightspeed/resources](lib/lightspeed/resources/), and there are scripts in [examples](examples/).

<br>

## API versions

Lightspeed is moving from versions like `2.0` to [dated versions](https://x-series-api.lightspeedhq.com/docs/versioning-strategy) like `2026-07`.

Choose one with `config.api_version`.

> **Setting `api_version` does not change every call.** Some methods have a fixed path and keep using the older API.

With `config.api_version = '2026-07'`:

| Call | Uses `api_version`? | Path |
|---|---|---|
| `all`, `find`, `create`, `update`, `destroy`, `auto_paginate_v2`, `each_page_v2` on every resource not listed below | ✅ Yes | `/api/2026-07/...` |
| `Product.all`, `find`, `create`, `destroy` and pagination | ✅ Yes | `/api/2026-07/products` |
| `Sale.all`, `find`, `update`, `destroy` and pagination | ✅ Yes | `/api/2026-07/sales` |
| Paths you build with `path.build(id)`, except on `Webhook` | ✅ Yes | `/api/2026-07/...` |
| `Product.inventory` | ❌ No | `/api/2.0/products/{id}/inventory` |
| `Product.image_upload` | ❌ No | `/api/2.0/products/{id}/actions/image_upload` |
| `Product.update`, `update_inventory` | ❌ No | `/api/products` (0.9) |
| `Product.find_v0_9` | ❌ No | `/api/products/{id}` (0.9) |
| `Sale.return` | ❌ No | `/api/2.0/sales/{id}/actions/return` |
| `Sale.create`, `finalize_return` | ❌ No | `/api/register_sales` (0.9) |
| `Sale.register_sale` | ❌ No | `/api/register_sales/{id}` (0.9) |
| `Customer.all_v0_9` | ❌ No | `/api/customers` (0.9) |
| All `Webhook` methods | ❌ No | `/api/webhooks` (0.9) |

These are not switched automatically because the dated API can need a different HTTP method, path or data for the same task.

To update a product through the dated API, call `put` with a built path:

```ruby
Lightspeed::Product.put(Lightspeed::Product.path.build('product-id'), common: { name: 'New name' })
```

<br>

## Pagination

`all` returns one page. To get the rest:

```ruby
# One page at a time. Best for large stores.
Lightspeed::Product.each_page_v2 do |products|
  products.each { |product| puts product[:name] }
end

# Every record in one array, all held in memory.
Lightspeed::Customer.auto_paginate_v2
```

Both accept the same filters as `all`, such as `deleted: true`.

<br>

## Errors and retries

```ruby
begin
  Lightspeed::Product.find('product-id')
rescue Lightspeed::NotFound
  puts 'No such product'
rescue Lightspeed::TooManyRequests => e
  puts "Rate limited, try again in #{e.response_headers[:retry_after]} seconds"
rescue Lightspeed::HttpError => e # any other API or connection error
  puts e.message                  # readable text
  puts e.response_headers         # the parsed error body
end
```

| Error | When |
|---|---|
| `BadRequest`, `Unauthorized`, `Forbidden`, `NotFound` | 400, 401, 403, 404 |
| `UnprocessableEntity` | 422, such as a validation error |
| `TooManyRequests` | 429, after retrying |
| `InternalServerError`, `ServiceUnavailable` | 500, 503 |
| `ConnectionError` | No response: timeout, dropped connection, DNS or TLS failure |

All of them inherit from `Lightspeed::HttpError`.

The rest are in [exception.rb](lib/lightspeed/exception.rb).

Requests are retried up to 3 times after a 429 or 503, waiting as long as the `Retry-After` header asks.

**A `POST` is not retried after a 503**, because it may have gone through and a second one could create a duplicate sale. Check before you resend it.

<br>

## Multiple stores and threads

`Lightspeed.configure` sets one global connection.

For more than one store, or in threaded code, build a connection for each store or thread and pass it to the call:

```ruby
connection = Lightspeed::Connection.build(
  Lightspeed::Config.new(domain_prefix: 'other-store', access_token: 'token', api_version: '2026-07')
)

Lightspeed::Product.all(connection: connection)
Lightspeed::Sale.auto_paginate_v2(connection: connection)
```

Without its own `api_version`, a connection uses the global one.

<br>

## OAuth and scopes

```ruby
auth = Lightspeed::Oauth2::AuthCode.new('your-store', 'client-id', 'client-secret', 'https://example.com/callback')

auth.authorize_url(scopes: %w[products:read sales:read]) # send the user here

token = auth.token_from_code('code-from-callback')
token = auth.refresh_token(token.token, token.refresh_token) # save the new refresh token each time
```

Lightspeed requires scopes for OAuth connections.

If you also list them in `config.scopes`, the gem raises `Lightspeed::ScopeError` before sending a request that needs one you left out.

See [scopes by resource](docs/scopes.md).

<br>

## Configuration

| Setting | Default | Notes |
|---|---|---|
| `domain_prefix` | `ENV['LIGHTSPEED_DOMAIN_PREFIX']` | Your store's subdomain |
| `access_token` | `ENV['LIGHTSPEED_ACCESS_TOKEN']` | OAuth or personal token |
| `api_version` | `2.0` | See [API versions](#api-versions) |
| `scopes` | none | Array or space-separated string. Turns on scope checks |
| `adapter` | `Faraday.default_adapter` | `:net_http_persistent` reuses connections. Add the `faraday-net_http_persistent` gem to use it |

Requests time out after 120 seconds.

<br>

## Development

```bash
bin/setup            # install dependencies
bundle exec rspec    # run the tests; coverage goes to coverage/index.html
bin/console          # try the gem in IRB
```

[Bug reports](https://github.com/gbs4ever/lightspeed-x-ruby/issues) and pull requests are welcome.

Please follow the [code of conduct](CODE_OF_CONDUCT.md).

<br>

## Credits

**Full credit goes first to [Yurkiv Misha](https://github.com/coaxsoft/vend-ruby-v2), who created the original gem.**

Yurkiv designed and built Vend Ruby v2, and its structure is still the foundation of this library: the resource classes, the request handling and the OAuth support.

Thank you, Yurkiv.

Later work built on that foundation:

- **James Stewart** [updated and renamed the gem](https://github.com/jystewart/lightspeed-retail-ruby) for Lightspeed Retail, adding cursor pagination, retries and OAuth scopes. This repository is forked from that version.
- **[gbs4ever](https://github.com/gbs4ever)** maintains [this fork](https://github.com/gbs4ever/lightspeed-x-ruby), adding dated API versions, better error handling and Hashie 6 support.

<br>

## License

[MIT](LICENSE.txt)
