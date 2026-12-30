import nl.jos.omi_notulen.LinkSetup;
import java.util.*;

class LinkSetupCheck implements LinkSetup.Port {
    record Job(long time, Runnable task) {}
    final PriorityQueue<Job> queue = new PriorityQueue<>(Comparator.comparingLong(Job::time));
    long now;
    int discoveries, mtu, reads, writes, codec = -1, failures, busy;
    String error = "";
    final LinkSetup link;
    LinkSetupCheck(boolean negotiate) {
        link = new LinkSetup(this, negotiate);
        link.start();
    }
    void advance(long ms) {
        long until = now + ms;
        while (!queue.isEmpty() && queue.peek().time <= until) {
            var job = queue.remove();
            now = job.time;
            job.task.run();
        }
        now = until;
    }
    public void after(long delay, Runnable task) { queue.add(new Job(now + delay, task)); }
    public void status(String message) {}
    public boolean discover() { discoveries++; return true; }
    public boolean requestMtu() { mtu++; return true; }
    public boolean readCodec() { reads++; return reads > busy; }
    public boolean enableAudio() { writes++; return true; }
    public void ready(int id) { codec = id; }
    public void failed(String reason) { failures++; error = reason; }
    static void check(boolean ok) { if (!ok) throw new AssertionError(); }
    void connect() {
        link.connected();
        link.connected();
        advance(2500);
        check(discoveries == 1);
        link.services(0, true, true);
    }
    void finish() {
        link.codecRead(21, 0);
        link.codecRead(21, 0);
        link.subscribed(0);
        link.subscribed(133);
        advance(30000);
        check(codec == 21 && writes == 1 && failures == 0 && discoveries == 1);
    }
    public static void main(String[] args) {
        var unsolicited = new LinkSetupCheck(true);
        unsolicited.link.mtuChanged(247, 0);
        unsolicited.connect();
        unsolicited.link.mtuChanged(247, 0);
        unsolicited.link.services(0, true, true);
        check(unsolicited.mtu == 0 && unsolicited.reads == 1);
        unsolicited.finish();

        var missing = new LinkSetupCheck(true);
        missing.connect();
        check(missing.reads == 0 && missing.mtu == 1);
        missing.advance(2100);
        missing.link.mtuChanged(517, 0);
        check(missing.reads == 1);
        missing.finish();

        var busy = new LinkSetupCheck(true);
        busy.busy = 2;
        busy.connect();
        busy.link.mtuChanged(23, 1);
        busy.advance(1000);
        check(busy.reads == 3);
        busy.finish();

        var fallback = new LinkSetupCheck(false);
        fallback.connect();
        check(fallback.mtu == 0 && fallback.reads == 1);
        fallback.finish();

        var failed = new LinkSetupCheck(false);
        failed.connect();
        failed.link.codecRead(20, 0);
        failed.link.subscribed(133);
        failed.advance(30000);
        check(failed.failures == 1 && failed.error.contains("Audiostream") &&
            failed.error.contains("133") && failed.codec == -1);

        var closed = new LinkSetupCheck(true);
        closed.link.connected();
        closed.link.close();
        closed.advance(30000);
        check(closed.discoveries == 0 && closed.failures == 0);

        var timeout = new LinkSetupCheck(false);
        timeout.connect();
        timeout.advance(30000);
        timeout.link.codecRead(21, 0);
        check(timeout.failures == 1 && timeout.error.contains("Audioformaat") && timeout.writes == 0);

        var unknown = new LinkSetupCheck(false);
        unknown.connect();
        unknown.link.codecRead(253, 0);
        check(unknown.error.contains("253") && unknown.writes == 0);
        System.out.println("8 BLE setup scenarios passed");
    }
}
