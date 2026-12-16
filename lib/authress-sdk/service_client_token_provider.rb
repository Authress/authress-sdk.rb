require 'time'
require 'json'
require 'logger'
require 'uri'
require 'jwt/eddsa'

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

      # Authress issues the key segment as standard base64, newer keys use base64url, so both alphabets are normalized to base64url before decoding.
      base64UrlKey = decodedAccessKey.privateKey.tr('+/', '-_').delete('=')
      pkcs8Der = Base64.urlsafe_decode64(base64UrlKey + '=' * (-base64UrlKey.length % 4))
      private_key = Ed25519::SigningKey.new(OpenSSL::PKey.read(pkcs8Der).raw_private_key)
      
      token = JWT.encode(jwt, private_key, 'EdDSA', { typ: 'at+jwt', alg: 'EdDSA', kid: decodedAccessKey.keyId })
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
