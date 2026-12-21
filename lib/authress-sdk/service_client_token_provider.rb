require 'time'
require 'json'
require 'logger'
require 'uri'
require 'jwt/eddsa'
require 'jwt/pq'

module AuthressSdk
  class ServiceClientTokenProvider    
    def initialize(client_access_key, custom_domain_url = nil)
      @custom_domain_url = custom_domain_url
      @client_access_key = client_access_key
      @cachedKeyData = nil
    end

    def sanitizeUrl(url)
      if url.nil?
        return nil
      end

      if (url.match(/^http/))
        return url
      end
    
      if (url.match(/^localhost/))
        return "http://#{url}"
      end
    
      return "https://#{url}"
    end

    def get_issuer(unsanitizedAuthressCustomDomain, decodedAccessKey)
      authressCustomDomain = sanitizeUrl(unsanitizedAuthressCustomDomain).gsub(/\/+$/, '')
      return "#{authressCustomDomain}/v1/clients/#{decodedAccessKey.clientId}"
    end

    ML_DSA_44_ACCESS_KEY_PREFIX = 'mldsa44-'

    # Authress issues the key segment as standard base64, newer keys use base64url, so both alphabets are normalized to base64url before decoding.
    def decode_either_base64_alphabet(value)
      base64UrlValue = value.tr('+/', '-_').delete('=')
      Base64.urlsafe_decode64(base64UrlValue + '=' * (-base64UrlValue.length % 4))
    end

    def signing_key(private_key_segment)
      unless private_key_segment.start_with?(ML_DSA_44_ACCESS_KEY_PREFIX)
        return ['EdDSA', Ed25519::SigningKey.new(OpenSSL::PKey.read(decode_either_base64_alphabet(private_key_segment)).raw_private_key)]
      end
      seed = decode_either_base64_alphabet(private_key_segment.delete_prefix(ML_DSA_44_ACCESS_KEY_PREFIX))
      if seed.bytesize != 32
        raise ArgumentError, "The ML-DSA-44 access key seed must be 32 bytes, it is #{seed.bytesize}"
      end
      ['ML-DSA-44', JWT::PQ::Key.from_seed(:ml_dsa_44, seed)]
    end

    def get_token()
      if @cachedKeyData && Time.now().to_i() + 3600 < @cachedKeyData[:expiresAtInSeconds]
        return @cachedKeyData[:token]
      end

      if @client_access_key.nil? || @client_access_key.split('.').length != 4
        raise ArgumentError, 'Invalid Service Client Access Key, expected the format clientId.keyId.accountId.privateKey'
      end

      accountId = @client_access_key.split('.')[2];
      decodedAccessKeyHash = {
        clientId: @client_access_key.split('.')[0],
        keyId: @client_access_key.split('.')[1],
        audience: "#{accountId}.accounts.authress.io",
        privateKey: @client_access_key.split('.')[3]
      }
      decodedAccessKey = Struct.new(*decodedAccessKeyHash.keys).new(*decodedAccessKeyHash.values)

      now = Time.now().to_i()
      jwt = {
        aud: decodedAccessKey.audience,
        iss: get_issuer(@custom_domain_url || "#{accountId}.api.authress.io", decodedAccessKey),
        sub: decodedAccessKey.clientId,
        client_id: decodedAccessKey.clientId,
        iat: now,
        # valid for 24 hours
        exp: now + 60 * 60 * 24,
        scope: 'openid'
      }

      algorithm, private_key = signing_key(decodedAccessKey.privateKey)
      token = JWT.encode(jwt, private_key, algorithm, { typ: 'at+jwt', alg: algorithm, kid: decodedAccessKey.keyId })
      @cachedKeyData = { token: token, expiresAtInSeconds: jwt[:exp] }
      return token
    end
  end
end

module JWTExtensions
  # Fixed because https://github.com/jwt/ruby-jwt/issues/334 is still broken
  def encode_header
    # https://github.com/jwt/ruby-jwt/blob/main/lib/jwt/encode.rb#L17
    @headers["alg"] = @headers["alg"].downcase == "ed25519" ? "EdDSA" : @headers["alg"]
    super
  end
end

module JWT
  class Encode
    prepend JWTExtensions
  end
end
