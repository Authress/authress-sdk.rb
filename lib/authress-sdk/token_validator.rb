require 'base64'
require 'uri'
require 'json'
require 'jwt'
require 'erb'

module AuthressSdk
  class TokenVerifier
   
    attr_accessor :key_map

    def initialize()
      @key_map = {}
    end
    
    def verify_token(authressCustomDomain, token)
      sanitized_domain = authressCustomDomain.gsub(/https?:\/\//, '')
      completeIssuerUrl = "https://#{sanitized_domain}"
      if token.nil?
        raise TokenVerificationError.new("Unauthorized: No token specified")
      end

      begin
        authenticationToken = token
        unverifiedPayload = JWT.decode(authenticationToken, nil, false)
      rescue JWT::DecodeError
        begin
          serviceClient = AuthressSdk::ServiceClientTokenProvider.new(token, completeIssuerUrl)
          authenticationToken = serviceClient.get_token()
          unverifiedPayload = JWT.decode(authenticationToken, nil, false)
        rescue Exception => e
          raise TokenVerificationError.new("Unauthorized: Invalid Token format: #{e}")
        end
      end

      if unverifiedPayload.nil?
        raise TokenVerificationError.new("Unauthorized: Invalid Token or Token not found")
      end

      kid = unverifiedPayload[1]["kid"]
      if kid.nil?
        raise TokenVerificationError.new("Unauthorized: No KID found in token")
      end

      issuer = unverifiedPayload[0]["iss"]
      if issuer.nil?
        raise TokenVerificationError.new("Unauthorized: No Issuer in token")
      end

      # The issuer must either be exactly the Authress custom domain, or otherwise it must be a service client issuer for that domain.
      # * Service client tokens must have the sub and the client_id exactly match the clientId in the issuer, and the keys are only ever fetched from that client's jwks.
      # * The clientId is everything after the /v1/clients/ up until the next path separator, and the jwks url is constructed from it, so that any trailing parts of the issuer are never used.
      issuerOrigin = completeIssuerUrl.sub(/\/+\z/, '')
      if issuer == issuerOrigin || issuer == "#{issuerOrigin}/"
        jwkKeyListUrl = "#{issuerOrigin}/.well-known/openid-configuration/jwks"
      else
        serviceClientIssuerPrefix = "#{issuerOrigin}/v1/clients/"
        unless issuer.start_with?(serviceClientIssuerPrefix)
          raise TokenVerificationError.new("Unauthorized: Issuer does not match")
        end
        clientId = issuer.delete_prefix(serviceClientIssuerPrefix).split('/', 2)[0]
        if clientId.nil? || clientId.empty? || clientId == '.' || clientId == '..' || clientId != unverifiedPayload[0]['client_id'] || clientId != unverifiedPayload[0]['sub']
          raise TokenVerificationError.new("Unauthorized: Service ID does not match token sub claim")
        end
        jwkKeyListUrl = "#{serviceClientIssuerPrefix}#{ERB::Util.url_encode(clientId)}/.well-known/openid-configuration/jwks"
      end

      jwkObject = get_public_key(jwkKeyListUrl, kid)
      jwk = jwkObject.verify_key()

      begin
        # https://github.com/jwt/ruby-jwt?tab=readme-ov-file
        decodedResult = JWT.decode(authenticationToken, jwk, true, { algorithm: 'EdDSA' })
        return decodedResult[0]
      rescue Exception => e
        raise TokenVerificationError.new("Unauthorized: Token is invalid - #{e}")
      end
    end

    def get_public_key(jwkKeyListUrl, kid)
      hashKey = "#{jwkKeyListUrl}|#{kid}"

      if @key_map[hashKey].nil?
        @key_map[hashKey] = get_key_uncached(jwkKeyListUrl, kid)
      end

      begin
        key = @key_map[hashKey]
        return key
      rescue
        @key_map[hashKey] = get_key_uncached(jwkKeyListUrl, kid)
        return @key_map[hashKey]
      end
    end

    def get_key_uncached(jwkKeyListUrl, kid)
      response = Typhoeus::Request.new(jwkKeyListUrl.to_s, { :method => :get, :ssl_verifypeer => true, :ssl_verifyhost => 2, :verbose => false }).run
      unless response.success?
        raise TokenVerificationError.new("Unauthorized: Failed to fetch jwks from: #{jwkKeyListUrl}")
      end

      jwks = JWT::JWK::Set.new(JSON.parse(response.body))

      key = jwks.find{|key| key[:kid] == kid }
      if key
        return key
      end

      raise TokenVerificationError.new("Unauthorized: KID was not found in the list of valid JWKs: #{kid}")
    end

    class TokenVerificationError < StandardError
      attr_reader :error_reason
      def initialize(msg)
        @error_reason = msg
        super(msg)
      end
    end

  end
end