=begin

=end

require 'spec_helper'
require 'json'
require 'date'

# Unit tests for AuthressSdk::ClientAccessKey

# Please update as you see appropriate
describe 'ClientAccessKey' do
  before do
    # run before each test
    @instance = AuthressSdk::ClientAccessKey.new
  end

  after do
    # run after each test
  end

  describe 'test an instance of ClientAccessKey' do
    it 'should create an instance of ClientAccessKey' do
      expect(@instance).to be_instance_of(AuthressSdk::ClientAccessKey)
    end
  end
  describe 'test attribute "key_id"' do
    it 'should work' do
      # assertion here. ref: https://www.relishapp.com/rspec/rspec-expectations/docs/built-in-matchers
    end
  end

  describe 'test attribute "client_id"' do
    it 'should work' do
      # assertion here. ref: https://www.relishapp.com/rspec/rspec-expectations/docs/built-in-matchers
    end
  end

  describe 'test attribute "generation_date"' do
    it 'should work' do
      # assertion here. ref: https://www.relishapp.com/rspec/rspec-expectations/docs/built-in-matchers
    end
  end

  describe 'test attribute "access_key"' do
    it 'should work' do
      # assertion here. ref: https://www.relishapp.com/rspec/rspec-expectations/docs/built-in-matchers
    end
  end

  describe 'test attribute "public_key" and "algorithm"' do
    it 'build_from_hash populates publicKey and algorithm' do
      key = AuthressSdk::ClientAccessKey.build_from_hash({ clientId: 'client', publicKey: 'MCowBQYDK2VwAyEA', algorithm: 'RS512' })
      expect(key.public_key).to eq('MCowBQYDK2VwAyEA')
      expect(key.algorithm).to eq('RS512')
    end

    it 'new populates public_key and algorithm' do
      key = AuthressSdk::ClientAccessKey.new(client_id: 'client', public_key: 'MCowBQYDK2VwAyEA', algorithm: 'EdDSA')
      expect(key.public_key).to eq('MCowBQYDK2VwAyEA')
      expect(key.algorithm).to eq('EdDSA')
    end

    it 'to_hash includes publicKey and algorithm when set' do
      key = AuthressSdk::ClientAccessKey.new(client_id: 'client', public_key: 'MCowBQYDK2VwAyEA', algorithm: 'EdDSA')
      expect(key.to_hash).to include(publicKey: 'MCowBQYDK2VwAyEA', algorithm: 'EdDSA')
    end

    it 'to_hash omits publicKey and algorithm when unset' do
      key = AuthressSdk::ClientAccessKey.new(client_id: 'client')
      expect(key.to_hash).not_to have_key(:publicKey)
      expect(key.to_hash).not_to have_key(:algorithm)
    end

    it 'accepts an algorithm outside the known set and stays valid' do
      key = AuthressSdk::ClientAccessKey.new(client_id: 'client', algorithm: 'ML-DSA-44')
      expect(key.algorithm).to eq('ML-DSA-44')
      expect(key.valid?).to eq(true)
    end

    it 'is valid without client_id, the spec requires no property' do
      key = AuthressSdk::ClientAccessKey.new(public_key: 'MCowBQYDK2VwAyEA')
      expect(key.valid?).to eq(true)
      expect(key.list_invalid_properties).to eq([])
    end
  end

end
