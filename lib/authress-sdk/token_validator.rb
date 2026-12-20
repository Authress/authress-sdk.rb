require 'base64'
require 'uri'
require 'json'
require 'jwt'
# jwt-pq verifies ML-DSA with its bundled liboqs, so it works on hosts whose OpenSSL is older than 3.5
require 'jwt/pq'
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

      rawJwk = get_public_key(jwkKeyListUrl, kid)

      algorithm = TokenVerifier.resolve_algorithm(rawJwk)
      unless TokenVerifier.supported?(algorithm, rawJwk)
        raise UnsupportedAlgorithmError.new(algorithm, rawJwk['kty'])
      end

      if rawJwk['kty'] == 'RSA'
        modulusBits = TokenVerifier.rsa_modulus_bits(rawJwk)
        if modulusBits < MINIMUM_RSA_MODULUS_BITS || modulusBits > MAXIMUM_RSA_MODULUS_BITS
          raise TokenVerificationError.new("Unauthorized: RSA key size #{modulusBits} bits is outside #{MINIMUM_RSA_MODULUS_BITS} to #{MAXIMUM_RSA_MODULUS_BITS}")
        end
      end

      begin
        jwk = JWT::JWK.new(rawJwk).verify_key()
        # https://github.com/jwt/ruby-jwt?tab=readme-ov-file
        decodedResult = JWT.decode(authenticationToken, jwk, true, { algorithm: algorithm })
        return decodedResult[0]
      rescue Exception => e
        raise TokenVerificationError.new("Unauthorized: Token is invalid - #{e}")
      end
    end

    MINIMUM_RSA_MODULUS_BITS = 2048
    MAXIMUM_RSA_MODULUS_BITS = 8192

    KEY_OF_SUPPORTED_ALGORITHM = {
      'EdDSA' => { 'kty' => 'OKP', 'crv' => 'Ed25519' },
      'RS256' => { 'kty' => 'RSA', 'crv' => nil },
      'RS512' => { 'kty' => 'RSA', 'crv' => nil },
      'ES384' => { 'kty' => 'EC', 'crv' => 'P-384' },
      'ES512' => { 'kty' => 'EC', 'crv' => 'P-521' },
      'ML-DSA-44' => { 'kty' => 'AKP', 'crv' => nil },
      'ML-DSA-65' => { 'kty' => 'AKP', 'crv' => nil },
      'ML-DSA-87' => { 'kty' => 'AKP', 'crv' => nil }
    }.freeze

    # The algorithm always comes from the JWK, the token header never selects it. A JWK without an alg uses the Authress default for its key type.
    def self.resolve_algorithm(rawJwk)
      return rawJwk['alg'] if rawJwk['alg'].is_a?(String) && !rawJwk['alg'].empty?
      return 'EdDSA' if rawJwk['kty'] == 'OKP' && rawJwk['crv'] == 'Ed25519'
      return 'RS512' if rawJwk['kty'] == 'RSA'
      # P-256 has no default, ES256 is not verified.
      return 'ES384' if rawJwk['kty'] == 'EC' && rawJwk['crv'] == 'P-384'
      return 'ES512' if rawJwk['kty'] == 'EC' && rawJwk['crv'] == 'P-521'
      nil
    end

    def self.rsa_modulus_bits(rawJwk)
      return 0 unless rawJwk['n'].is_a?(String)
      Base64.urlsafe_decode64(rawJwk['n'] + '=' * (-rawJwk['n'].length % 4)).unpack1('H*').to_i(16).bit_length
    rescue ArgumentError
      0
    end

    def self.supported?(algorithm, rawJwk)
      expected = KEY_OF_SUPPORTED_ALGORITHM[algorithm]
      !expected.nil? && expected['kty'] == rawJwk['kty'] && expected['crv'] == rawJwk['crv']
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

      begin
        jwks = JSON.parse(response.body)
      rescue JSON::ParserError
        raise TokenVerificationError.new("Unauthorized: The JWKS could not be read")
      end

      keys = jwks.is_a?(Hash) && jwks['keys'].is_a?(Array) ? jwks['keys'] : []
      # Authress adds new key types to the JWKS over time, so only the entry matching the kid is ever interpreted.
      key = keys.find { |entry| entry.is_a?(Hash) && entry['kid'].is_a?(String) && entry['kid'] == kid }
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

    # The token was signed by a key whose algorithm this SDK version does not verify, so the caller must be treated as Unauthorized.
    # Upgrading the SDK adds support for newer algorithms published in the Authress JWKS.
    class UnsupportedAlgorithmError < TokenVerificationError
      attr_reader :algorithm
      def initialize(algorithm, key_type)
        @algorithm = algorithm
        super("Unauthorized: Unsupported algorithm '#{algorithm || '(none)'}' for key type '#{key_type || '(none)'}'")
      end
    end

  end
end