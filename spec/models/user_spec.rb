require 'rails_helper'

describe User do
  let(:user) { FactoryBot.create(:user) }
  subject { user }

  describe '#before_save' do
    it 'chomps username attr, so there is no new lines chars at the end' do
      username = "FooBoo\n"
      user =
        User.new(username: username, email: 'foo@boo.biz', password: '12345678')
      expect(user.save).to be(true)
      expect(user.username).to eq(username.chomp)
    end
  end

  describe '#admin?' do
    it 'is true when the column is set' do
      expect(FactoryBot.build(:user, admin: true).admin?).to be(true)
    end

    # It used to be true for this address regardless of the column, and sign-up
    # does not confirm addresses.
    it 'ignores the admin@aircasting.org address' do
      expect(
        FactoryBot.build(:user, email: 'admin@aircasting.org', admin: false).admin?,
      ).to be(false)
    end

    it 'is false when the column is nil' do
      expect(FactoryBot.build(:user, admin: nil).admin?).to be(false)
    end
  end

  describe '.find_for_database_authentication' do
    let!(:user) { FactoryBot.create(:user, email: 'found@example.com') }

    it 'finds by email' do
      expect(User.find_for_database_authentication(email: 'found@example.com')).to eq(user)
    end

    it 'returns nil for an array of addresses instead of raising' do
      expect(
        User.find_for_database_authentication(email: ['found@example.com', 'x@example.net']),
      ).to be_nil
    end

    it 'returns nil for a hash login instead of raising' do
      expect(User.find_for_database_authentication(login: { email: 'found@example.com' })).to be_nil
    end
  end

  describe '#as_json' do
    subject { user.as_json }

    it { is_expected.to include('username' => user.username) }
  end
end
