module AuthressSdk
  # Keeps the public key of each verification key id for an hour and then fetches it from Authress again, so that a key deleted in Authress stops verifying tokens within the hour no matter how often it is used.
  # A key id that Authress does not know is remembered as empty for a minute, so that unknown key ids sent by an attacker cause one fetch each and not one per request.
  # When Authress cannot be reached the last answer is used, whether that was a key or empty, and when there is no last answer the failure is raised.
  class VerificationKeyCache
    FOUND_KEY_TTL_SECONDS = 60 * 60
    KEY_NOT_FOUND_TTL_SECONDS = 60
    MAXIMUM_ENTRIES_PER_KIND = 1000

    class PendingFetch
      attr_accessor :key, :error
      def initialize
        @mutex = Mutex.new
        @finished = ConditionVariable.new
        @done = false
      end

      def finish
        @mutex.synchronize do
          @done = true
          @finished.broadcast
        end
      end

      def wait
        @mutex.synchronize { @finished.wait(@mutex) until @done }
      end
    end

    attr_accessor :clock

    def initialize(clock = -> { Time.now.to_f })
      @clock = clock
      @mutex = Mutex.new
      @found_keys = {}
      @empty_keys = {}
      @pending_fetches = {}
    end

    # cache_key must include the JWKS url and the key id, the same key id requested from two different service clients or accounts has two different answers.
    # The block returns the key, nil when Authress does not have the key, and raises when it cannot be determined.
    # Returns the key, or nil when there is no such key.
    def get(cache_key)
      entry = nil
      pending = nil
      is_fetching_thread = false
      @mutex.synchronize do
        entry = @found_keys[cache_key] || @empty_keys[cache_key]
        lifetime = entry && entry[:key] ? FOUND_KEY_TTL_SECONDS : KEY_NOT_FOUND_TTL_SECONDS
        return entry[:key] if entry && @clock.call < entry[:fetched_at] + lifetime
        pending = @pending_fetches[cache_key]
        if pending.nil?
          pending = @pending_fetches[cache_key] = PendingFetch.new
          is_fetching_thread = true
        end
      end

      if is_fetching_thread
        begin
          pending.key = yield
          store(cache_key, pending.key)
        rescue StandardError => error
          pending.error = error
        ensure
          @mutex.synchronize { @pending_fetches.delete(cache_key) }
          pending.finish
        end
      else
        pending.wait
      end

      if pending.error
        return entry[:key] if entry
        raise pending.error
      end
      pending.key
    end

    private

    def store(cache_key, key)
      @mutex.synchronize do
        @found_keys.delete(cache_key)
        @empty_keys.delete(cache_key)
        entries = key ? @found_keys : @empty_keys
        entries[cache_key] = { key: key, fetched_at: @clock.call }
        # Hashes iterate in insertion order, and every store re-inserts, so the first entry is the one fetched longest ago.
        entries.shift while entries.length > MAXIMUM_ENTRIES_PER_KIND
      end
    end
  end
end
