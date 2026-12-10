package io.github.stateofme;

import org.junit.Test;
import static org.junit.Assert.assertEquals;

public class UpdateTimingTest {
    @Test
    public void computesCoalescingDelays() {
        assertEquals("initial", 0, UpdateTiming.delay(1, 0));
        assertEquals("burst", 1100, UpdateTiming.delay(1000, 1000));
        assertEquals("remaining interval", 600, UpdateTiming.delay(1500, 1000));
        assertEquals("heartbeat", 0, UpdateTiming.delay(5000, 1000));
    }
}
