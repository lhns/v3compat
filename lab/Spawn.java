// Spawn THREADS SECONDS [idle|trap]: threads that keep starting /bin/true (posix_spawn through jspawnhelper; FORK or
// VFORK with -Djdk.lang.Process.launchMechanism) for SECONDS, then print "done N". For lab/jspawn.sh's SIGTERM storms.
// idle: the threads sleep instead. trap: SIGTERM is handled (counted), a failed start is counted and the loop goes on,
// so one run takes a storm for its whole length and ends with 0. Prints "ready" once the handler is in.
// time: no signal; each spawn's start() and waitFor() timed, printed as "time" lines: percentiles, a log2 histogram
// in ms, and the spawns per 0.5 s.
import java.util.*;
import java.util.concurrent.atomic.AtomicLong;

public class Spawn {
    public static void main(String[] a) throws Exception {
        int threads = Integer.parseInt(a[0]);
        long end = System.nanoTime() + Long.parseLong(a[1]) * 1_000_000_000L;
        String mode = a.length > 2 ? a[2] : "";
        AtomicLong n = new AtomicLong(), errs = new AtomicLong(), hits = new AtomicLong();
        if (mode.equals("trap")) sun.misc.Signal.handle(new sun.misc.Signal("TERM"), s -> hits.incrementAndGet());
        System.out.println("ready");
        long t0 = System.nanoTime();
        List<long[]> rec = Collections.synchronizedList(new ArrayList<>());
        Thread[] t = new Thread[threads];
        for (int i = 0; i < threads; i++) {
            t[i] = new Thread(() -> {
                while (System.nanoTime() < end) {
                    try {
                        if (mode.equals("idle")) Thread.sleep(10);
                        else if (mode.equals("time")) {
                            long s0 = System.nanoTime();
                            Process p = new ProcessBuilder("/bin/true").start();
                            long s1 = System.nanoTime();
                            p.waitFor();
                            rec.add(new long[] {s0 - t0, s1 - s0, System.nanoTime() - s1});
                        } else new ProcessBuilder("/bin/true").start().waitFor();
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
        if (mode.equals("time")) report(rec);
        System.out.println("done " + n.get() + " errors " + errs.get() + " signals " + hits.get());
    }

    static void report(List<long[]> rec) {
        for (int k = 1; k <= 2; k++) {
            final int c = k;
            long[] v = rec.stream().mapToLong(x -> x[c]).sorted().toArray();
            if (v.length == 0) return;
            StringBuilder b = new StringBuilder("time " + (c == 1 ? "start" : "wait") + " ms n=" + v.length);
            for (double q : new double[] {0, .1, .5, .9, .99, 1})
                b.append(String.format(" p%d=%.2f", (int) (q * 100), v[(int) Math.min(v.length - 1, q * v.length)] / 1e6));
            int[] h = new int[24];
            for (long x : v) h[Math.min(23, 64 - Long.numberOfLeadingZeros(Math.max(1, x / 125_000)))]++;
            b.append(" hist(<=ms):");
            for (int i = 0; i < 24; i++) if (h[i] > 0) b.append(String.format(" %s:%d", i == 0 ? "0.125" : String.valueOf((1L << i) / 8.0), h[i]));
            System.out.println(b);
        }
        int[] per = new int[20];
        for (long[] x : rec) per[(int) Math.min(19, x[0] / 500_000_000L)]++;
        System.out.println("time per 0.5s: " + Arrays.toString(per));
        List<long[]> s = new ArrayList<>(rec);
        s.sort(Comparator.comparingLong(x -> -(x[1] + x[2])));
        StringBuilder b = new StringBuilder("time slowest (at s, start ms, wait ms):");
        for (int i = 0; i < Math.min(8, s.size()); i++)
            b.append(String.format(" (%.2f %.1f %.1f)", s.get(i)[0] / 1e9, s.get(i)[1] / 1e6, s.get(i)[2] / 1e6));
        System.out.println(b);
    }
}
