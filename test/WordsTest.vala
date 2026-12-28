void test_split () {
    var words = Cellmere.Words.split ("The 'quick' café's 2 fox-es, A1.");
    string[] expected = { "The", "quick", "café's", "fox", "es", "A1" };
    assert_cmpint (words.length, CompareOperator.EQ, expected.length);
    for (int i = 0; i < expected.length; i++) {
        assert_cmpstr (words[i].text, CompareOperator.EQ, expected[i]);
    }
    assert_cmpint (words[1].start, CompareOperator.EQ, 5);
    assert_cmpint (words[1].end, CompareOperator.EQ, 10);
    assert_cmpint (Cellmere.Words.split ("12 + 3").length, CompareOperator.EQ, 0);
}

void test_at () {
    Cellmere.Words.Word word;
    assert_true (Cellmere.Words.at ("big red fox", 5, out word));
    assert_cmpstr (word.text, CompareOperator.EQ, "red");
    // Just after a word still means that word
    assert_true (Cellmere.Words.at ("big red fox", 3, out word));
    assert_cmpstr (word.text, CompareOperator.EQ, "big");
    assert_false (Cellmere.Words.at ("a  b", 2, out word));
    assert_false (Cellmere.Words.at ("", 0, out word));
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/words/split", test_split);
    Test.add_func ("/words/at", test_at);
    return Test.run ();
}
