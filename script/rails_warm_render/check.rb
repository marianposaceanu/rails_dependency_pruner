# frozen_string_literal: true

require "action_view"
require "digest"
require "json"
require "rails"
require "timeout"

abort "Use CRuby 4.x" if RUBY_ENGINE != "ruby" || !RUBY_VERSION.start_with?("4.")
abort "Use Rails 8.1.4.1" if Rails.version != "8.1.4.1"
view_class = ActionView::Base.with_empty_template_cache
view = view_class.empty
handler = ActionView::Template.handler_for_extension(:erb)

def fixture(source, name, handler)
  ActionView::Template.new(source, name, handler, locals: [], virtual_path: name, format: :html)
end

template = fixture("<%= local_assigns.fetch(:value) %>", "capacity_test", handler)
results = []
capacities = []
if ActionView::Template.private_method_defined?(:reserve_render_buffer)
  trace = TracePoint.new(:return) { |event| capacities << event.binding.local_variable_get(:capacity) }
  trace.enable(target: ActionView::Template.instance_method(:reserve_render_buffer))
end

# Repeated lengths, a changed bucket, both eligibility boundaries and a large outlier.
sizes = [0, 1_023, 1_024, 1_024, 1_024, 6_000, 6_000, 6_000, 16_384, 16_384, 16_384, 16_385, 32_000]
sizes.each do |size|
  value = "x" * size
  result = template.render(view, { value: value })
  raise "Rendered bytes changed" unless result == value
  raise "Expected mutable safe result" if result.frozen? || !result.html_safe?
  results << [result.class.name, result.encoding.name, Digest::SHA256.hexdigest(result)]
end
if trace
  expected = [1_280, 1_280, 6_912, 6_912, 18_432, 18_432]
  raise "Unexpected capacity across size changes" if capacities != expected
end

# A public caller supplies its own backing buffer. The template must append to it.
3.times { template.render(view, { value: "x" * 6_000 }) }
hits = capacities.size
external = ActionView::OutputBuffer.new("prefix ")
raw = external.raw_buffer
result = template.render(view, { value: "<&>" }, external)
raise "Expected nil when rendering into a supplied buffer" unless result.nil?
raise "Caller buffer was replaced" unless external.raw_buffer.equal?(raw)
raise "Caller buffer was preallocated" unless hits == capacities.size
results << raw.dup

# Let a template retain its raw String and return a normal safe String to the caller.
source = '<% local_assigns.fetch(:observe).call(@output_buffer.raw_buffer) %>' \
         '<%= local_assigns.fetch(:value) %><%= capture { " & safe".html_safe } %>'
captured = fixture(source, "capture_test", handler)
captured_raw = nil
observe = ->(string) { captured_raw = string }
locals = { value: ("é" * 800) + "<text>", observe: observe }
3.times do
  result = captured.render(view, locals)
  original = result.dup
  captured_raw << " raw mutation"
  raise "Returned string shared mutations" unless result == original
  result.safe_concat(" returned mutation")
  raise "Raw string shared mutations" if captured_raw.end_with?(" returned mutation")
  results << [original.class.name, original.encoding.name, Digest::SHA256.hexdigest(original)]
end
results << captured.render(view, { value: "<em>safe</em>".html_safe, observe: observe }).to_str

# A custom handler can return an object other than the template's buffer.
custom_handler = Object.new
def custom_handler.call(_template, _source)
  "local_assigns.fetch(:value)"
end
custom = fixture("unused", "custom_test", custom_handler)
value = +"custom response"
raise "Custom return replaced" unless custom.render(view, { value: value }).equal?(value)
other = ActionView::OutputBuffer.new("custom buffer")
results << custom.render(view, { value: other })
begin
  template.render(view, {})
  raise "Expected template failure"
rescue ActionView::Template::Error => error
  results << error.cause.class.name
end

frozen_template = fixture("<%= local_assigns.fetch(:value) %>", "encoding_test", handler)
3.times { frozen_template.render(view, { value: "x" * 6_000 }) }
frozen_template.freeze
saved_encoding = Encoding.default_internal
begin
  Encoding.default_internal = Encoding::ISO_8859_1
  latin = ("a".b * 5_999 + "\xE9".b).force_encoding(Encoding::ISO_8859_1)
  binary = "a".b * 5_999 + "\xFF".b
  [latin, binary].each do |input|
    result = frozen_template.render(view, { value: input.html_safe })
    raise "Frozen template changed bytes or encoding" if result.b != input.b || result.encoding != input.encoding
    results << [result.encoding.name, Digest::SHA256.hexdigest(result)]
  end
ensure
  Encoding.default_internal = saved_encoding
end

gate = Queue.new
threads = 8.times.map do |index|
  Thread.new do
    local_view = view_class.empty
    gate.pop
    sizes.rotate(index).map do |size|
      value = "<" + "t" * size
      html = template.render(local_view, { value: value })
      raise "Concurrent output changed" unless html == "&lt;" + "t" * size
      Digest::SHA256.hexdigest(html)
    end
  end
end
threads.size.times { gate << true }
results.concat(Timeout.timeout(20) { threads.map(&:value) })
trace&.disable
if trace
  raise "Capacity hint never applied" if capacities.empty?
  raise "Capacity hint above bound" if capacities.max > 18_432
end
puts JSON.generate(
  digest: Digest::SHA256.hexdigest(JSON.generate(results)), concurrent_renders: sizes.size * threads.size,
  hint_hits: capacities.size, largest_hint: capacities.max
)
