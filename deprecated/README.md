# Deprecated: vend-ruby-v2

Kept for reference only. Nothing here is loaded, tested or included in the published gem.

- `vend.gemspec.disabled` packaged this library under its old name, `vend-ruby-v2`. The extension was changed because Bundler looks for `.gemspec` files in subfolders.
- `lib/vend/` is the original `Vend` code, replaced by `lib/lightspeed/`.

`require 'vend'` and constants such as `Vend::Product` still work. They come from `lib/vend.rb`, which points `Vend` at `Lightspeed`.
