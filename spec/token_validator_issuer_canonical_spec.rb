require "jwt"
require "ed25519"
require "base64"
require "spec_helper"

customDomain = 'authress.token-validation.test'
clientId = 'client_abc'

describe AuthressSdk::TokenVerifier do
  describe "verify_token() issuer canonical form" do
    signing_key = Ed25519::SigningKey.generate
    public_jwk = {
      "alg": "EdDSA", "kty": "OKP", "crv": "Ed25519",
      "x": Base64.urlsafe_encode64(signing_key.verify_key.to_bytes, padding: false)
    }

    def verify_outcome(signing_key, public_jwk, customDomain, issuer_path, sub, userinfo = '', client_id_claim = :sub)
      issuer = "https://#{userinfo}#{customDomain}#{issuer_path}"
      payload = { 'iss' => issuer, 'sub' => sub, 'exp' => Time.now.to_i + 3600 }
      payload['client_id'] = client_id_claim == :sub ? sub : client_id_claim unless client_id_claim.nil?
      token = JWT.encode(payload, signing_key, 'EdDSA', { kid: 'kid-case' })

      verifier = AuthressSdk::TokenVerifier.new()
      allow(verifier).to receive(:get_key_uncached) { JWT::JWK.new(public_jwk) }
      begin
        verifier.verify_token("https://#{customDomain}", token)
        return :accepted, verifier
      rescue StandardError
        return :rejected, verifier
      end
    end

    [
      ['issuer with no path', '', 'user_alice', :sub, :accepted],
      ['issuer with only a trailing slash', '/', 'user_alice', :sub, :accepted],
      ['service client token with its own sub', "/v1/clients/#{clientId}", clientId, :sub, :accepted],
      ['service client with trailing slash and its own sub', "/v1/clients/#{clientId}/", clientId, :sub, :accepted],
      ['service client with trailing parts after the client id and its own sub', "/v1/clients/#{clientId}/extra", clientId, :sub, :accepted],
      ['service client token claiming another sub', "/v1/clients/#{clientId}", 'user_alice', clientId, :rejected],
      ['service client token claiming another sub and client_id', "/v1/clients/#{clientId}", 'user_alice', :sub, :rejected],
      ['service client token with a different client_id', "/v1/clients/#{clientId}", clientId, 'client_other', :rejected],
      ['service client token without a client_id', "/v1/clients/#{clientId}", clientId, nil, :rejected],
      ['service client with trailing parts claiming another sub', "/v1/clients/#{clientId}/extra", 'user_alice', :sub, :rejected],
      ['uppercase version segment', "/V1/clients/#{clientId}", 'user_alice', :sub, :rejected],
      ['uppercase clients segment', "/v1/Clients/#{clientId}", 'user_alice', :sub, :rejected],
      ['other version segment', "/v10/clients/#{clientId}", 'user_alice', :sub, :rejected],
      ['issuer with an arbitrary non-client path', '/tenant/custom', 'user_alice', :sub, :rejected],
      ['client path nested below another prefix', "/tenant/v1/clients/#{clientId}", 'user_alice', :sub, :rejected],
      ['empty client id', '/v1/clients/', '', :sub, :rejected],
      ['empty client id followed by more path', "/v1/clients//#{clientId}", clientId, :sub, :rejected],
      ['dot segment as the client id', '/v1/clients/.', '.', :sub, :rejected],
      ['parent segment as the client id', '/v1/clients/..', '..', :sub, :rejected],
      ['double slash before the client path', "//v1/clients/#{clientId}", clientId, :sub, :rejected],
      ['double trailing slash on the top level issuer', '//', 'user_alice', :sub, :rejected],
      ['query appended to the top level issuer', '?', 'user_alice', :sub, :rejected]
    ].each do |label, issuer_path, sub, client_id_claim, expected|
      it label do
        outcome, verifier = verify_outcome(signing_key, public_jwk, customDomain, issuer_path, sub, '', client_id_claim)
        expect(outcome).to eq(expected)
        expect(verifier).not_to have_received(:get_key_uncached) if expected == :rejected
      end
    end

    it 'rejects an issuer with userinfo without fetching keys' do
      outcome, verifier = verify_outcome(signing_key, public_jwk, customDomain, "/v1/clients/#{clientId}", clientId, 'user@')
      expect(outcome).to eq(:rejected)
      expect(verifier).not_to have_received(:get_key_uncached)
    end

    it 'requests the jwks from the top level issuer for a top level issuer' do
      outcome, verifier = verify_outcome(signing_key, public_jwk, customDomain, '/', 'user_alice')
      expect(outcome).to eq(:accepted)
      expect(verifier).to have_received(:get_key_uncached).with("https://#{customDomain}/.well-known/openid-configuration/jwks", 'kid-case')
    end

    it 'requests the jwks from the client path and never from trailing parts of the issuer' do
      outcome, verifier = verify_outcome(signing_key, public_jwk, customDomain, "/v1/clients/#{clientId}/extra/", clientId)
      expect(outcome).to eq(:accepted)
      expect(verifier).to have_received(:get_key_uncached).with("https://#{customDomain}/v1/clients/#{clientId}/.well-known/openid-configuration/jwks", 'kid-case')
    end

    it 'requests the jwks with the client id url encoded so that encoded client ids cannot resolve to a different client' do
      outcome, verifier = verify_outcome(signing_key, public_jwk, customDomain, '/v1/clients/%63lient_abc', '%63lient_abc')
      expect(outcome).to eq(:accepted)
      expect(verifier).to have_received(:get_key_uncached).with("https://#{customDomain}/v1/clients/%2563lient_abc/.well-known/openid-configuration/jwks", 'kid-case')
    end
  end
end
