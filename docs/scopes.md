# OAuth scopes by resource

The scope each resource needs. Lightspeed's [scope documentation](https://x-series-api.lightspeedhq.com/docs/scopes) has the full list.

| Resource | Read scope | Write scope(s) |
|---|---|---|
| Brand, Tag, ProductType, ProductImage | `products:read` | `products:write` |
| Consignment | `consignments:read` | `consignments:write:inventory_count` / `consignments:write:stock_order` / `consignments:write:stock_transfer` |
| Customer, CustomerGroup | `customers:read` | `customers:write` |
| Inventory | `inventory:read` | — |
| Outlet | `outlets:read` | — |
| OutletProductTax, Tax | `taxes:read` | `taxes:write` |
| PaymentType | `payment_types:read` | — |
| PriceBook, PriceBookProduct | `products:read:price_books` | `products:write:price_books` |
| Product | `products:read` | `products:write` |
| Register | `registers:read` | — |
| Sale | `sales:read` | `sales:write` |
| Supplier | `suppliers:read` | `suppliers:write` |
| User | `users:read` | `users:write` |
| Webhook | `webhooks` | `webhooks` |

A few methods differ from their resource: `Product.inventory` needs `inventory:read`. `Consignment` writes need any one of the scopes listed.

You can also look a scope up in code:

```ruby
Lightspeed::Sale.scope_required(:create)       # => "sales:write"
Lightspeed::Product.scope_required(:inventory) # => "inventory:read"
```
