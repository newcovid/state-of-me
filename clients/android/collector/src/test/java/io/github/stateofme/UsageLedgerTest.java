package io.github.stateofme;

import org.junit.Test;
import java.time.Instant;
import static org.junit.Assert.assertEquals;

public class UsageLedgerTest {
    @Test
    public void accountsMidnightOverlapsLockDuplicatesAndDst() {
        long t = Instant.parse("2026-10-23T23:59:00Z").toEpochMilli();
        UsageLedger l = new UsageLedger("UTC", t);
        l.event(t, 15, null, null);
        l.event(t, 17, null, null);
        l.event(t + 1000, 18, null, null);
        l.event(t + 1000, 1, "app", "A");
        l.event(t + 2000, 1, "app", "B");
        l.event(t + 3000, 2, "app", "A");
        l.advance(t + 120000);
        assertEquals(60000, l.days.get("2026-10-23").screen);
        assertEquals(60000, l.days.get("2026-10-24").screen);
        assertEquals(59000, l.days.get("2026-10-23").unlocked);
        assertEquals(1, l.days.get("2026-10-23").unlocks);
        assertEquals(59000, l.days.get("2026-10-23").apps.get("app").ms);
        assertEquals(1, l.days.get("2026-10-23").apps.get("app").opens);

        l.event(t + 120000, 16, null, null);
        l.advance(t + 180000);
        assertEquals(60000, l.days.get("2026-10-24").screen);
        assertEquals(60000, l.days.get("2026-10-24").apps.get("app").ms);

        l.event(t, 15, null, null);
        assertEquals(t + 180000, l.cursor); // duplicate older data cannot add time

        UsageLedger missing = new UsageLedger("UTC", t);
        missing.advance(t + 60000);
        assertEquals(0, missing.days.firstEntry().getValue().known);

        // A repeated local hour during DST contributes to the same histogram bucket, not a duplicated day.
        long dst = Instant.parse("2026-11-01T05:00:00Z").toEpochMilli();
        UsageLedger d = new UsageLedger("America/New_York", dst);
        d.event(dst, 15, null, null);
        d.event(dst, 18, null, null);
        d.advance(dst + 7200000);
        assertEquals(7200000, d.days.firstEntry().getValue().hours[1]);
        assertEquals(7200000, d.days.firstEntry().getValue().screen);
        d.event(dst + 7200000, 26, null, null);
        d.advance(dst + 7260000);
        assertEquals(7200000, d.days.firstEntry().getValue().screen);
    }
}
