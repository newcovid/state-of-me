package io.github.stateofme;

import org.junit.Test;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

public class AppFilterTest {
    @Test
    public void enforcesAllowlistBlacklistAndFailClosedModes() {
        assertFalse(AppFilter.allows("whitelist", "", "", "app", "app"));
        assertTrue(AppFilter.allows("whitelist", "app,other", "", "app", "app"));
        assertFalse(AppFilter.allows("whitelist", "app.other", "", "app", "app"));
        assertFalse(AppFilter.allows("blacklist", "", "app", "app", "app"));
        assertTrue(AppFilter.allows("blacklist", "", "secret", "app", "app"));
        assertFalse(AppFilter.allows("off", "app", "", "app", "app"));
        assertFalse(AppFilter.allows("unknown", "app", "", "app", "app"));
        assertFalse(AppFilter.allows("blacklist", "", "", "app", ""));
        assertFalse(AppFilter.allows("blacklist", "", "", "app", "invisible.app"));
    }
}
