require 'spec_helper'

describe AuthressSdk::VerificationKeyCache do
  HOUR = 60 * 60 unless defined?(HOUR)
  MINUTE = 60 unless defined?(MINUTE)
  SOURCE_DOWN = StandardError.new('source is down') unless defined?(SOURCE_DOWN)

  # Answers each call with the next outcome, the last outcome repeats; an Exception outcome is raised.
  class Source
    attr_reader :calls
    def initialize(*outcomes)
      @outcomes = outcomes
      @calls = 0
    end
    def fetch
      @calls += 1
      @last = @outcomes.shift if @outcomes.length > 0
      raise @last if @last.is_a?(Exception)
      @last
    end
  end

  let(:clock_state) { { now: 1_900_000_000.0 } }
  let(:cache) { AuthressSdk::VerificationKeyCache.new(-> { clock_state[:now] }) }
  def tick(seconds)
    clock_state[:now] += seconds
  end
  def key_of(kid, **extra)
    { 'kid' => kid, 'kty' => 'OKP' }.merge(extra.transform_keys(&:to_s))
  end

  it 'fetches a key that exists once and serves it from the cache until an hour has passed' do
    source = Source.new(key_of('key1'))
    cache.get('url|key1') { source.fetch }
    tick(HOUR - 1)

    expect(cache.get('url|key1') { source.fetch }).to eq(key_of('key1'))
    expect(source.calls).to eq(1)
  end

  it 'fetches a key again once an hour has passed even when it was used every minute, and the new answer replaces the old one' do
    source = Source.new(key_of('key1', version: 1), key_of('key1', version: 2))
    60.times do
      cache.get('url|key1') { source.fetch }
      tick(MINUTE)
    end

    expect(cache.get('url|key1') { source.fetch }['version']).to eq(2)
    expect(source.calls).to eq(2)
  end

  it 'is empty after an hour when the source no longer has the key, even though it was used until then' do
    source = Source.new(key_of('key1'), nil)
    cache.get('url|key1') { source.fetch }
    tick(HOUR)

    expect(cache.get('url|key1') { source.fetch }).to be_nil
  end

  it 'serves a key from the cache after the hour when the source cannot be reached' do
    source = Source.new(key_of('key1'), SOURCE_DOWN)
    cache.get('url|key1') { source.fetch }
    tick(HOUR)

    expect(cache.get('url|key1') { source.fetch }).to eq(key_of('key1'))
  end

  it 'fetches again on the next request after the source could not be reached, and then replaces the cache' do
    source = Source.new(key_of('key1', version: 1), SOURCE_DOWN, key_of('key1', version: 3))
    cache.get('url|key1') { source.fetch }
    tick(HOUR)
    cache.get('url|key1') { source.fetch }

    expect(cache.get('url|key1') { source.fetch }['version']).to eq(3)
  end

  it 'fetches a key that does not exist once for a minute however many requests ask for it' do
    source = Source.new(nil)
    cache.get('url|unknown') { source.fetch }
    tick(MINUTE - 1)

    expect(cache.get('url|unknown') { source.fetch }).to be_nil
    expect(source.calls).to eq(1)
  end

  it 'fetches a missing key again after a minute, and finds it when it was created in the meantime' do
    source = Source.new(nil, key_of('new-key'))
    cache.get('url|new-key') { source.fetch }
    tick(MINUTE)

    expect(cache.get('url|new-key') { source.fetch }).to eq(key_of('new-key'))
  end

  it 'serves an empty answer after the minute when the source cannot be reached' do
    source = Source.new(nil, SOURCE_DOWN)
    cache.get('url|unknown') { source.fetch }
    tick(MINUTE)

    expect(cache.get('url|unknown') { source.fetch }).to be_nil
  end

  it 'raises the failure and caches nothing when the source cannot be reached and nothing was cached' do
    source = Source.new(SOURCE_DOWN, key_of('key1'))

    expect { cache.get('url|key1') { source.fetch } }.to raise_error(SOURCE_DOWN)
    expect(cache.get('url|key1') { source.fetch }).to eq(key_of('key1'))
  end

  it 'keeps a separate answer for every key id' do
    source = Source.new(key_of('key1'), nil)

    expect(cache.get('url|key1') { source.fetch }).to eq(key_of('key1'))
    expect(cache.get('url|key2') { source.fetch }).to be_nil
    expect(cache.get('url|key1') { source.fetch }).to eq(key_of('key1'))
  end

  it 'keeps a separate answer for the same key id of two different JWKS urls' do
    source = Source.new(key_of('key1', owner: 'client-a'), key_of('key1', owner: 'client-b'))

    client_a = cache.get('https://auth.example.com/v1/clients/a/jwks|key1') { source.fetch }
    client_b = cache.get('https://auth.example.com/v1/clients/b/jwks|key1') { source.fetch }

    expect([client_a['owner'], client_b['owner']]).to eq(%w[client-a client-b])
  end

  it 'shares one fetch of the same key id between concurrent requests' do
    release = Queue.new
    calls = Queue.new
    slow_source = lambda do
      calls << 1
      release.pop
      key_of('key1')
    end

    threads = Array.new(3) { Thread.new { cache.get('url|key1') { slow_source.call } } }
    sleep(0.01) while calls.empty?
    release << true
    results = threads.map(&:value)

    expect(results).to eq([key_of('key1')] * 3)
    expect(calls.size).to eq(1)
  end

  it 'keeps at most 1000 keys and removes the one fetched longest ago first' do
    source = Source.new(key_of('any'))
    1001.times { |index| cache.get("url|key#{index}") { source.fetch } }
    expect(source.calls).to eq(1001)

    cache.get('url|key1') { source.fetch }
    cache.get('url|key1000') { source.fetch }
    expect(source.calls).to eq(1001)

    cache.get('url|key0') { source.fetch }
    expect(source.calls).to eq(1002)
  end

  it 'keeps at most 1000 empty answers, separately from the keys' do
    key_source = Source.new(key_of('any'))
    empty_source = Source.new(nil)
    cache.get('url|real-key') { key_source.fetch }
    1001.times { |index| cache.get("url|unknown#{index}") { empty_source.fetch } }

    cache.get('url|real-key') { key_source.fetch }
    cache.get('url|unknown1000') { empty_source.fetch }
    expect(key_source.calls).to eq(1)
    expect(empty_source.calls).to eq(1001)

    cache.get('url|unknown0') { empty_source.fetch }
    expect(empty_source.calls).to eq(1002)
  end
end
