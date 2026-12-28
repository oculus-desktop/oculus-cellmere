/** Finding words in a cell's text, for the thesaurus. */
namespace Cellmere.Words {
    private bool part_of_word (unichar c) {
        return c.isalnum () || c.ismark () || c == '\'' || c == '’';
    }

    /** A word and where it sits, in characters. */
    public struct Word {
        public string text;
        public int start;
        public int end;
    }

    /** The words of `text` in order, numbers left out. */
    public Word[] split (string text) {
        Word[] words = {};
        var current = new StringBuilder ();
        var start = 0;
        var at = 0;
        var letters = false;
        unichar c;
        int i = 0;
        while (true) {
            var more = text.get_next_char (ref i, out c);
            if (more && part_of_word (c)) {
                if (current.len == 0) {
                    start = at;
                }
                current.append_unichar (c);
                letters = letters || c.isalpha ();
            } else if (current.len > 0) {
                // Quote marks around a word are not part of it
                var word = current.str;
                var first = start;
                while (word.has_prefix ("'") || word.has_prefix ("’")) {
                    word = word.substring (word.index_of_nth_char (1));
                    first++;
                }
                while (word.has_suffix ("'") || word.has_suffix ("’")) {
                    word = word.substring (0, word.index_of_nth_char (word.char_count () - 1));
                }
                if (letters) {
                    words += Word () { text = word, start = first, end = first + word.char_count () };
                }
                current.truncate (0);
                letters = false;
            }
            if (!more) {
                break;
            }
            at++;
        }
        return words;
    }

    /** The word the caret at character `position` is in or just after; false when it is in none. */
    public bool at (string text, int position, out Word found) {
        found = Word () { text = "", start = 0, end = 0 };
        foreach (var word in split (text)) {
            if (position >= word.start && position <= word.end) {
                found = word;
                return true;
            }
        }
        return false;
    }
}
