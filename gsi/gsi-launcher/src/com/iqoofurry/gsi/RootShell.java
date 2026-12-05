package com.iqoofurry.gsi;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.util.concurrent.TimeUnit;

/** Тонкая обёртка над su -c. Все root-команды идут только отсюда. */
public final class RootShell {

    public static final class Result {
        public final int code;
        public final String out;
        public final String err;
        public final boolean timeout;

        Result(int code, String out, String err, boolean timeout) {
            this.code = code;
            this.out = out;
            this.err = err;
            this.timeout = timeout;
        }

        public String all() {
            StringBuilder b = new StringBuilder();
            if (out != null && out.length() > 0) b.append(out);
            if (err != null && err.length() > 0) {
                if (b.length() > 0) b.append('\n');
                b.append(err);
            }
            return b.toString();
        }
    }

    private RootShell() {}

    public static Result run(String command) {
        return run(command, 60);
    }

    public static Result run(String command, long timeoutSeconds) {
        Process p = null;
        StreamReader out = null;
        StreamReader err = null;
        try {
            p = Runtime.getRuntime().exec(new String[]{"su", "-c", command});
            out = new StreamReader(p.getInputStream());
            err = new StreamReader(p.getErrorStream());
            out.start();
            err.start();

            boolean finished = p.waitFor(timeoutSeconds, TimeUnit.SECONDS);
            if (!finished) {
                p.destroy();
            }
            out.join(3000);
            err.join(3000);
            int code = finished ? p.exitValue() : -1;
            return new Result(code, out.text(), err.text(), !finished);
        } catch (Exception e) {
            return new Result(-1, "", e.toString(), false);
        } finally {
            if (p != null) p.destroy();
        }
    }

    /** Проверка «root реально работает», а не просто установлен su. */
    public static boolean isRoot() {
        Result r = run("id -u", 12);
        return r.code == 0 && "0".equals(r.out.trim());
    }

    private static final class StreamReader extends Thread {
        private final InputStream in;
        private final ByteArrayOutputStream buf = new ByteArrayOutputStream();

        StreamReader(InputStream in) {
            this.in = in;
            setDaemon(true);
        }

        @Override
        public void run() {
            byte[] b = new byte[8192];
            try {
                int n;
                while ((n = in.read(b)) > 0) {
                    buf.write(b, 0, n);
                }
            } catch (Exception ignored) {
            }
        }

        String text() {
            return buf.toString();
        }
    }
}
