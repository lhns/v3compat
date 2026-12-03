// Spawn THREADS SECONDS: threads that keep starting /bin/true (posix_spawn through jspawnhelper, or vfork with
// -Djdk.lang.Process.launchMechanism=VFORK) for SECONDS, then print "done N". For lab/jspawn.sh's SIGTERM storms.
public class Spawn {
    public static void main(String[] a) throws Exception {
        int threads = Integer.parseInt(a[0]);
        long end = System.nanoTime() + Long.parseLong(a[1]) * 1_000_000_000L;
        java.util.concurrent.atomic.AtomicLong n = new java.util.concurrent.atomic.AtomicLong();
        Thread[] t = new Thread[threads];
        for (int i = 0; i < threads; i++) {
            t[i] = new Thread(() -> {
                try {
                    while (System.nanoTime() < end) {
                        new ProcessBuilder("/bin/true").start().waitFor();
                        n.incrementAndGet();
                    }
                } catch (Exception e) {
                    throw new RuntimeException(e);
                }
            });
            t[i].start();
        }
        for (Thread x : t) x.join();
        System.out.println("done " + n.get());
    }
}
