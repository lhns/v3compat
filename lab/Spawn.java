// Spawn THREADS SECONDS [idle|trap]: threads that keep starting /bin/true (posix_spawn through jspawnhelper; FORK or
// VFORK with -Djdk.lang.Process.launchMechanism) for SECONDS, then print "done N". For lab/jspawn.sh's SIGTERM storms.
// idle: the threads sleep instead. trap: SIGTERM is handled (counted), a failed start is counted and the loop goes on,
// so one run takes a storm for its whole length and ends with 0. Prints "ready" once the handler is in.
import java.util.concurrent.atomic.AtomicLong;

public class Spawn {
    public static void main(String[] a) throws Exception {
        int threads = Integer.parseInt(a[0]);
        long end = System.nanoTime() + Long.parseLong(a[1]) * 1_000_000_000L;
        String mode = a.length > 2 ? a[2] : "";
        AtomicLong n = new AtomicLong(), errs = new AtomicLong(), hits = new AtomicLong();
        if (mode.equals("trap")) sun.misc.Signal.handle(new sun.misc.Signal("TERM"), s -> hits.incrementAndGet());
        System.out.println("ready");
        Thread[] t = new Thread[threads];
        for (int i = 0; i < threads; i++) {
            t[i] = new Thread(() -> {
                while (System.nanoTime() < end) {
                    try {
                        if (mode.equals("idle")) Thread.sleep(10);
                        else new ProcessBuilder("/bin/true").start().waitFor();
                        n.incrementAndGet();
                    } catch (Exception e) {
                        if (!mode.equals("trap")) throw new RuntimeException(e);
                        errs.incrementAndGet();
                    }
                }
            });
            t[i].start();
        }
        for (Thread x : t) x.join();
        System.out.println("done " + n.get() + " errors " + errs.get() + " signals " + hits.get());
    }
}
