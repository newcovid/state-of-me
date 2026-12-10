package io.github.stateofme;

import org.junit.Test;
import java.util.Collections;
import java.util.List;
import java.util.Locale;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;

public class LyricsTest {
    @Test
    public void parsesTimelinesAndComputesWindows() {
        String lrc = "[00:01.50]first\n[00:03.000][00:06.00]second\n[00:08]last";
        assertNull("before first line", Lyrics.current(lrc, 1000));
        assertEquals("fraction", "first", Lyrics.current(lrc, 1500));
        assertEquals("multiple stamps", "second", Lyrics.current(lrc, 6000));
        assertEquals("seek backwards", "first", Lyrics.current(lrc, 2000));
        assertEquals("last line", "last", Lyrics.current(lrc, 9000));
        assertNull("malformed", Lyrics.current("[999999999999999999999:00]bad", 10000));

        StringBuilder dense = new StringBuilder();
        for (int i = 0; i < 40; i++) {
            dense.append(String.format(Locale.ROOT, "[00:%02d]line%d\n", i, i));
        }
        List<Lyrics.Line> timeline = Lyrics.parse(dense.toString());
        Lyrics.Window w = Lyrics.window(timeline, 500, 90000);
        assertEquals("dense window size", 16, w.lines.size());
        assertEquals("dense window end", 16000, w.end);
        assertEquals("dense window start", 0, w.start);

        w = Lyrics.window(timeline, 20000, 90000);
        assertEquals("forward seek start", 20000, w.lines.get(0).at);
        assertEquals("forward seek end", 36000, w.end);

        w = Lyrics.window(timeline, 1000, 90000);
        assertEquals("backward seek", 1000, w.lines.get(0).at);

        assertNull("empty lyrics", Lyrics.window(Collections.emptyList(), 0, 0));

        w = Lyrics.window(Lyrics.parse("[00:10]first"), 0, 12000);
        assertEquals("intro start", 0, w.start);
        assertEquals("intro duration end", 12001, w.end);
        assertEquals("intro first line at", 10000, w.lines.get(0).at);

        List<Lyrics.Line> lines = Lyrics.parse("[offset:500]\n[00:03]b\n[00:01]a\n[00:03]translation");
        assertEquals("timeline size", 2, lines.size());
        assertEquals("offset first", 500, lines.get(0).at);
        assertEquals("offset second", 2500, lines.get(1).at);
        assertEquals("duplicate replaces text", "translation", lines.get(1).text);
    }
}
