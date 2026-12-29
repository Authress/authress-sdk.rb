require 'spec_helper'
require 'jwt'
require 'base64'

# Pins that the verifier derives the expected issuer solely from the injected Authress api url: the api url is the only
# accepted issuer for account tokens, and api_url/v1/clients/{clientId} is the only accepted issuer for service client
# minted tokens, where the clientId must equal both the sub and the client_id claims. The jwks is always fetched from the
# matched origin, never from the raw token issuer, so a token can never steer the key lookup to a lookalike or attacker host.
describe 'AuthressSdk::TokenVerifier issuer canonical form' do
  API_URL = 'https://authress.token-validation.test'.freeze
  ORIGIN = API_URL
  CLIENT_ID = 'client_abc'.freeze

  # The private segment of the access key whose public key is the fixed JWK below, so signed tokens verify against it.
  PRIVATE_KEY_SEGMENT = 'MC4CAQAwBQYDK2VwBCIEIDVjjrIVCH3dVRq4ixRzBwjVHSoB2QzZ2iJuHq1Wshwp'.freeze
  SIGNING_KEY = Ed25519::SigningKey.new(OpenSSL::PKey.read(Base64.strict_decode64(PRIVATE_KEY_SEGMENT)).raw_private_key)
  PUBLIC_JWK = { 'alg' => 'EdDSA', 'kty' => 'OKP', 'crv' => 'Ed25519', 'x' => 'JxtSC5tZZJuaW7Aeu5Kh_3tgCpPZRkHaaFyTj5sQ3KU' }.freeze

  def build_token(issuer, sub, kid, client_id_claim)
    payload = { 'iss' => issuer, 'sub' => sub, 'client_id' => client_id_claim, 'iat' => Time.now.to_i, 'exp' => Time.now.to_i + 3600 }
    JWT.encode(payload, SIGNING_KEY, 'EdDSA', { typ: 'at+jwt', alg: 'EdDSA', kid: kid })
  end

  def verify_outcome(issuer_path, sub, kid, client_id_claim: :use_sub, host: ORIGIN)
    resolved_client_id_claim = client_id_claim == :use_sub ? sub : client_id_claim
    token = build_token("#{host}#{issuer_path}", sub, kid, resolved_client_id_claim)
    verifier = AuthressSdk::TokenVerifier.new
    fetched = []
    allow(verifier).to receive(:get_key_uncached) do |url, requested_kid|
      fetched << url
      JWT::JWK.new(PUBLIC_JWK.merge('kid' => requested_kid))
    end
    begin
      verifier.verify_token(API_URL, token)
      { outcome: :accepted, fetched: fetched }
    rescue StandardError
      { outcome: :rejected, fetched: fetched }
    end
  end

  client_id = CLIENT_ID
  origin = ORIGIN

  cases = [
    ['issuer with no path',                                     '',                                'user_alice', :use_sub,       :accepted],
    ['issuer with only a trailing slash',                       '/',                               'user_alice', :use_sub,       :accepted],
    ['service client token with its own sub',                   "/v1/clients/#{client_id}",        client_id,    :use_sub,       :accepted],
    ['service client with trailing slash and its own sub',      "/v1/clients/#{client_id}/",       client_id,    :use_sub,       :accepted],
    ['service client with trailing parts after the client id',  "/v1/clients/#{client_id}/extra",  client_id,    :use_sub,       :accepted],
    ['service client token claiming another sub',               "/v1/clients/#{client_id}",        'user_alice', client_id,      :rejected],
    ['service client token claiming another sub and client_id', "/v1/clients/#{client_id}",        'user_alice', :use_sub,       :rejected],
    ['service client token with a different client_id',         "/v1/clients/#{client_id}",        client_id,    'client_other', :rejected],
    ['service client token without a client_id',                "/v1/clients/#{client_id}",        client_id,    nil,            :rejected],
    ['service client with trailing parts claiming another sub', "/v1/clients/#{client_id}/extra",  'user_alice', :use_sub,       :rejected],
    ['uppercase version segment',                               "/V1/clients/#{client_id}",        'user_alice', :use_sub,       :rejected],
    ['uppercase clients segment',                               "/v1/Clients/#{client_id}",        'user_alice', :use_sub,       :rejected],
    ['other version segment',                                   "/v10/clients/#{client_id}",       'user_alice', :use_sub,       :rejected],
    ['arbitrary non-client path',                               '/tenant/custom',                  'user_alice', :use_sub,       :rejected],
    ['client path nested below another prefix',                 "/tenant/v1/clients/#{client_id}", 'user_alice', :use_sub,       :rejected],
    ['empty client id',                                         '/v1/clients/',                    '',           :use_sub,       :rejected],
    ['empty client id followed by more path',                   "/v1/clients//#{client_id}",       client_id,    :use_sub,       :rejected],
    ['dot segment as the client id',                            '/v1/clients/.',                   '.',          :use_sub,       :rejected],
    ['parent segment as the client id',                         '/v1/clients/..',                  '..',         :use_sub,       :rejected]
  ]

  cases.each_with_index do |(label, issuer_path, sub, client_id_claim, expected), index|
    it "is #{expected} for #{label}" do
      result = verify_outcome(issuer_path, sub, "kid-#{index}", client_id_claim: client_id_claim)
      expect(result[:outcome]).to eq(expected)
      expect(result[:fetched]).to eq([]) if expected == :rejected
    end
  end

  it 'fetches jwks from the top level issuer for an account token' do
    result = verify_outcome('/', 'user_alice', 'kid-top')
    expect(result[:outcome]).to eq(:accepted)
    expect(result[:fetched]).to eq(["#{origin}/.well-known/openid-configuration/jwks"])
  end

  it 'fetches jwks from the client path and never from trailing parts of the issuer' do
    result = verify_outcome("/v1/clients/#{client_id}/extra/", client_id, 'kid-mech')
    expect(result[:outcome]).to eq(:accepted)
    expect(result[:fetched]).to eq(["#{origin}/v1/clients/#{client_id}/.well-known/openid-configuration/jwks"])
  end

  it 'url-encodes the client id so an encoded id cannot resolve to a different client' do
    encoded_client_id = '%63lient_abc'
    result = verify_outcome("/v1/clients/#{encoded_client_id}", encoded_client_id, 'kid-enc')
    expect(result[:outcome]).to eq(:accepted)
    expect(result[:fetched]).to eq(["#{origin}/v1/clients/%2563lient_abc/.well-known/openid-configuration/jwks"])
  end

  [
    ['lookalike host with the configured host as a subdomain prefix', "#{ORIGIN}.evil.example"],
    ['attacker host with the configured origin embedded in the path', "https://evil.example/#{ORIGIN.sub('https://', '')}"],
    ['attacker host with the configured origin as userinfo',          "https://#{ORIGIN.sub('https://', '')}@evil.example"]
  ].each do |label, host|
    it "rejects an issuer on an #{label} without fetching" do
      result = verify_outcome("/v1/clients/#{CLIENT_ID}", CLIENT_ID, 'kid-look', host: host)
      expect(result[:outcome]).to eq(:rejected)
      expect(result[:fetched]).to eq([])
    end
  end
end
