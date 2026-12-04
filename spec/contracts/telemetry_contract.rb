# frozen_string_literal: true

# Behavioural contract shared by every Telemetry implementation (in-memory,
# OpenTelemetry). Include it in a group that defines:
#
#   telemetry         the adapter under test
#   spans_recorded    Array of { name:, attributes: (String keys), error: Boolean }
#   metrics_recorded  Array of { name:, value:, attributes: } in call order
#   flush_count       Integer, how many times the invocation flush ran
#
# Metric attributes always use the two dimensions the SLO metrics carry
# (Synthetic and Outcome, both Strings), so every adapter can render them.
RSpec.shared_examples 'a telemetry port' do
  let(:metric_attributes) { { 'Synthetic' => 'false', 'Outcome' => 'created' } }

  describe '#in_span' do
    it 'runs the block once, yields a span handle and returns the block value' do
      yielded = []
      result = telemetry.in_span('greeting.create') do |span|
        yielded << span
        :block_value
      end

      expect(result).to eq(:block_value)
      expect(yielded.size).to eq(1)
      expect(yielded.first).to respond_to(:set, :record_error)
    end

    it 'records the span name with its initial attributes and values added through set' do
      telemetry.in_span('greeting.create', attributes: { 'initial' => 'yes' }) do |span|
        span.set('outcome', 'created')
      end

      span = spans_recorded.find { |s| s[:name] == 'greeting.create' }
      expect(span[:attributes]).to include('initial' => 'yes', 'outcome' => 'created')
      expect(span[:error]).to be(false)
    end

    it 'marks the span as an error and sets error.type through record_error' do
      telemetry.in_span('greeting.create') { |span| span.record_error('unavailable') }

      span = spans_recorded.find { |s| s[:name] == 'greeting.create' }
      expect(span[:error]).to be(true)
      expect(span[:attributes]).to include('error.type' => 'unavailable')
    end
  end

  describe '#count' do
    it 'counts 1 by default and records the attributes' do
      telemetry.count('Requests', attributes: metric_attributes)

      expect(metrics_recorded).to eq(
        [{ name: 'Requests', value: 1, attributes: metric_attributes }]
      )
    end

    it 'counts the given value' do
      telemetry.count('Requests', value: 3, attributes: metric_attributes)

      expect(metrics_recorded.map { |m| m[:value] }).to eq([3])
    end
  end

  describe '#record' do
    it 'records the value with its attributes' do
      telemetry.record('Duration', value: 25.5, attributes: metric_attributes)

      expect(metrics_recorded).to eq(
        [{ name: 'Duration', value: 25.5, attributes: metric_attributes }]
      )
    end
  end

  describe '#invocation' do
    it 'yields exactly once and returns the block value' do
      yielded = 0
      result = telemetry.invocation(carrier: {}) do
        yielded += 1
        :handled
      end

      expect(result).to eq(:handled)
      expect(yielded).to eq(1)
    end

    it 'flushes after the block returns' do
      telemetry.invocation(carrier: {}) { :handled }

      expect(flush_count).to eq(1)
    end

    it 'flushes when the block raises and lets the exception propagate unchanged' do
      expect { telemetry.invocation(carrier: {}) { raise ArgumentError, 'boom' } }
        .to raise_error(ArgumentError, 'boom')

      expect(flush_count).to eq(1)
    end

    it 'still runs the block exactly once when reading the carrier fails' do
      broken_carrier = Class.new do
        def method_missing(*) = raise('carrier is broken')
        def respond_to_missing?(*) = true
      end.new
      yielded = 0

      result = telemetry.invocation(carrier: broken_carrier) do
        yielded += 1
        :handled
      end

      expect(result).to eq(:handled)
      expect(yielded).to eq(1)
    end
  end
end
