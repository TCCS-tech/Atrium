# frozen_string_literal: true

# Disable libvips operation caching so unique one-off license scans aren't retained
# in native C memory (outside Ruby's GC) on memory-constrained Render instances.
require "vips"

Vips.cache_set_max(0)
