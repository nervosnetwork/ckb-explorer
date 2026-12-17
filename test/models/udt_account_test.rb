require "test_helper"

class UdtAccountTest < ActiveSupport::TestCase
  context "associations" do
    should belong_to(:address)
  end

  context "validations" do
    should validate_presence_of(:amount)
    should validate_numericality_of(:decimal).allow_nil.is_greater_than_or_equal_to(0).is_less_than_or_equal_to(39)
    should validate_numericality_of(:amount).is_greater_than_or_equal_to(0)
  end

  test "#udt_icon_file caches icon by udt_id instead of udt_account id" do
    Rails.cache.clear
    udt = create(:udt, icon_file: "https://example.com/icon.png")
    account1 = create(:udt_account, udt:)
    account2 = create(:udt_account, udt:)

    assert_equal "https://example.com/icon.png", account1.udt_icon_file
    assert_equal "https://example.com/icon.png", Rails.cache.read(["Udt", "icon_file", udt.id])
    assert_nil Rails.cache.read(["UdtAccount", "udt_icon_file", account1.id])
    assert_equal "https://example.com/icon.png", account2.udt_icon_file
    assert_nil Rails.cache.read(["UdtAccount", "udt_icon_file", account2.id])
  end
end
