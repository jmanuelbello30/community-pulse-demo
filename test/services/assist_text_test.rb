require "test_helper"

class AssistTextTest < ActiveSupport::TestCase
  def reason_for(text)
    assert_raises(AssistText::InvalidError) { AssistText.normalize!(text) }.reason
  end

  test "strips the text" do
    assert_equal "fuga de agua", AssistText.normalize!("  \n fuga de agua \t ")
  end

  test "removes NUL bytes before stripping" do
    assert_equal "fuga", AssistText.normalize!("\u0000 fuga \u0000")
    assert_equal "fugaagua", AssistText.normalize!("fuga\u0000agua")
  end

  test "rejects blank text, including NUL bytes mixed with spaces" do
    [ "", "   ", "\n\t", "\u0000", "\u0000 \u0000", " \u0000\u0000 " ].each do |text|
      assert_equal "blank", reason_for(text), text.inspect
    end
  end

  test "accepts exactly the maximum length and rejects one more" do
    assert_equal AssistText::MAX_LENGTH, AssistText.normalize!("a" * AssistText::MAX_LENGTH).length
    assert_equal "too_long", reason_for("a" * (AssistText::MAX_LENGTH + 1))
  end

  test "the length is measured after removing NUL bytes and stripping" do
    padded = "  #{'a' * AssistText::MAX_LENGTH} \u0000\u0000 "

    assert_equal AssistText::MAX_LENGTH, AssistText.normalize!(padded).length
  end
end
