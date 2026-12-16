require 'spec_helper'
require 'json'

describe 'ServiceClientsApi#request_access_key' do
  let(:request_url) { 'https://authress.sdk.test/v1/clients/sc_fixture/access-keys' }
  let(:created_key_body) do
    '{"keyId":"abcd","clientId":"sc_fixture","publicKey":"MCowBQYDK2VwAyEA","algorithm":"EdDSA",' \
    '"generationDate":"2024-01-15T12:00:00.000Z","clientSecret":"secret","accessKey":"sc_fixture.abcd.acc_fixture.key"}'
  end
  let(:captured_requests) { [] }
  let(:service_clients_api) do
    authress_client = AuthressSdk::AuthressClient.new
    authress_client.base_url = 'https://authress.sdk.test'
    AuthressSdk::ServiceClientsApi.new(authress_client)
  end

  before do
    Typhoeus::Config.block_connection = true
    requests = captured_requests
    body = created_key_body
    Typhoeus.stub(request_url).and_return do |request|
      requests << request
      Typhoeus::Response.new(code: 201, headers: { 'Content-Type' => 'application/links+json' }, body: body)
    end
  end

  after do
    Typhoeus::Expectation.clear
    Typhoeus::Config.block_connection = false
  end

  it 'posts the uploaded public key and algorithm as the json body' do
    client_access_key = AuthressSdk::ClientAccessKey.new(public_key: 'MCowBQYDK2VwAyEA', algorithm: 'RS512')

    service_clients_api.request_access_key('sc_fixture', client_access_key: client_access_key)

    expect(captured_requests.length).to eq(1)
    expect(captured_requests.first.options[:method]).to eq(:post)
    expect(captured_requests.first.base_url).to eq(request_url)
    expect(captured_requests.first.options[:headers]['Content-Type']).to eq('application/json')
    expect(JSON.parse(captured_requests.first.options[:body])).to eq('publicKey' => 'MCowBQYDK2VwAyEA', 'algorithm' => 'RS512')
  end

  it 'never sends readOnly properties' do
    client_access_key = AuthressSdk::ClientAccessKey.new(
      key_id: 'abcd', client_id: 'sc_fixture', generation_date: '2024-01-15T12:00:00.000Z',
      client_secret: 'secret', access_key: 'x', public_key: 'MCowBQYDK2VwAyEA'
    )

    service_clients_api.request_access_key('sc_fixture', client_access_key: client_access_key)

    expect(JSON.parse(captured_requests.first.options[:body])).to eq('publicKey' => 'MCowBQYDK2VwAyEA')
  end

  it 'accepts the client access key as a hash and drops unknown keys' do
    service_clients_api.request_access_key('sc_fixture', client_access_key: { publicKey: 'MCowBQYDK2VwAyEA', algorithm: 'RS512', keyId: 'abcd', other: 1 })

    expect(JSON.parse(captured_requests.first.options[:body])).to eq('publicKey' => 'MCowBQYDK2VwAyEA', 'algorithm' => 'RS512')
  end

  it 'sends no body when no client access key is given' do
    service_clients_api.request_access_key('sc_fixture')

    expect(captured_requests.length).to eq(1)
    expect(captured_requests.first.options[:method]).to eq(:post)
    expect(captured_requests.first.options[:body]).to be_nil
  end

  it 'returns all seven properties of the created access key' do
    created = service_clients_api.request_access_key('sc_fixture')

    expect(created.key_id).to eq('abcd')
    expect(created.client_id).to eq('sc_fixture')
    expect(created.public_key).to eq('MCowBQYDK2VwAyEA')
    expect(created.algorithm).to eq('EdDSA')
    expect(created.generation_date).to eq('2024-01-15T12:00:00.000Z')
    expect(created.client_secret).to eq('secret')
    expect(created.access_key).to eq('sc_fixture.abcd.acc_fixture.key')
  end

  context 'when the response only has a keyId' do
    let(:created_key_body) { '{"keyId":"abcd"}' }

    it 'leaves every other property nil' do
      created = service_clients_api.request_access_key('sc_fixture')

      expect(created.key_id).to eq('abcd')
      expect([created.client_id, created.public_key, created.algorithm, created.generation_date, created.client_secret, created.access_key]).to all(be_nil)
    end
  end
end
