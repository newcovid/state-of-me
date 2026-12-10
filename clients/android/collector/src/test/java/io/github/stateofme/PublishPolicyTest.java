package io.github.stateofme;

import org.junit.Test;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

public class PublishPolicyTest {
    @Test
    public void enforcesHeartbeatDedupBackoffAndLyricTiming() {
        PublishPolicy p = new PublishPolicy();
        assertTrue("initial snapshot", p.shouldPublish(0, "idle", false));
        p.accepted(0, "idle", Long.MAX_VALUE);
        for (int t = 1000; t < 20000; t += 1000) {
            assertFalse("unchanged snapshot suppressed", p.shouldPublish(t, "idle", false));
        }
        assertEquals("deadline survives local samples", 15000, p.nextDelay(5000, false));
        assertEquals("apps poll locally", 5000, p.nextDelay(5000, true));
        assertTrue("heartbeat", p.shouldPublish(20000, "idle", false));
        assertTrue("pause retracts music", p.shouldPublish(2000, "paused", false));
        assertTrue("seek resynchronizes", p.shouldPublish(2000, "idle", true));

        p.failed(2000);
        assertFalse("events respect backoff", p.shouldPublish(6999, "changed", true));
        assertTrue("retry keeps dirty state", p.shouldPublish(7000, "changed", false));
        p.failed(7000);
        assertEquals("backoff skips polling", 10000, p.nextDelay(7000, true));
        for (int i = 0; i < 10; i++) p.failed(7000);
        assertEquals("retry ceiling", 300000, p.nextDelay(7000, false));

        p.reconnect();
        assertTrue("reconnect refreshes unchanged state", p.shouldPublish(7001, "idle", false));
        p.accepted(8000, "song", 4000);
        assertTrue("lyric deadline", p.shouldPublish(12000, "song", false));
        assertEquals("speed-aware window refill", 2000, PublishPolicy.lyricDelay(10000, 24000, 2));
        assertEquals("dense lyrics bounded by rate limit", 1100, PublishPolicy.lyricDelay(10000, 11000, 1));
        assertEquals("zero speed", Long.MAX_VALUE, PublishPolicy.lyricDelay(10000, 11000, 0));

        int uploads = 0;
        p = new PublishPolicy();
        for (int t = 0; t < 3600000; t += 5000) {
            if (p.shouldPublish(t, "idle", false)) {
                uploads++;
                p.accepted(t, "idle", Long.MAX_VALUE);
            }
        }
        assertEquals("one stable hour uploads 180 instead of 720", 180, uploads);
    }
}
