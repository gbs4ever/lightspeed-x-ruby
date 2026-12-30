# WARNING: this creates, updates and deletes a customer in the store it connects to.
# Use a test store.

require 'lightspeed'

Lightspeed.configure do |config|
  config.domain_prefix = ENV['LIGHTSPEED_DOMAIN_PREFIX']
  config.access_token = ENV['LIGHTSPEED_ACCESS_TOKEN']
  config.api_version = '2026-07'
end

# List customers
customers = Lightspeed::Customer.all
puts customers

# Get a Customer
customer = customers[:data].first
puts Lightspeed::Customer.find(customer[:id]) if customer

# Create a Customer
customer = Lightspeed::Customer.create(first_name: 'Test', last_name: 'Test')[:data]
puts customer

# Update a Customer
puts Lightspeed::Customer.update(customer[:id], phone: '1234567890')

# Destroy a Customer
puts Lightspeed::Customer.destroy(customer[:id])
