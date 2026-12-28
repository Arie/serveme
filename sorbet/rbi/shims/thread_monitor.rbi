# typed: true

# Ruby 4.1 renamed Monitor to Thread::Monitor; Sorbet's stdlib only has ::Monitor.
Thread::Monitor = ::Monitor
