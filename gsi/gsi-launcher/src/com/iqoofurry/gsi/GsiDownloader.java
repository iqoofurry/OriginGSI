package com.iqoofurry.gsi;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.security.MessageDigest;
import java.util.concurrent.atomic.AtomicBoolean;

/** Загрузка GSI-архива с докачкой по Range и проверкой sha256. */
public final class GsiDownloader {

    public interface Listener {
        void onDownloadProgress(long done, long total, long bytesPerSec);
        void onVerifyProgress(int percent);
        void onStatus(String text);
    }

    private GsiDownloader() {}

    /**
     * @return true, если файл скачан и sha256 совпал.
     *         При отмене/ошибке бросает IOException или возвращает false.
     */
    public static boolean download(String url, File target, String expectedSha,
                                   long expectedSize, Listener listener,
                                   AtomicBoolean cancel) throws Exception {
        File part = new File(target.getPath() + ".part");

        if (target.isFile()) {
            if (expectedSize > 0 && target.length() == expectedSize
                    && expectedSha.equals(HashUtil.sha256(target))) {
                listener.onStatus("Архив уже скачан");
                return true;
            }
            target.delete();
        }

        long offset = part.isFile() ? part.length() : 0;
        if (expectedSize > 0 && offset > expectedSize) {
            part.delete();
            offset = 0;
        }

        HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
        c.setConnectTimeout(30000);
        c.setReadTimeout(60000);
        c.setInstanceFollowRedirects(true);
        c.setRequestProperty("User-Agent", "OriginGSI/1.0");
        c.setRequestProperty("Accept", "*/*");
        if (offset > 0) c.setRequestProperty("Range", "bytes=" + offset + "-");

        int code = c.getResponseCode();
        listener.onStatus("HTTP " + code);

        if (code == 416 && offset > 0) {
            // Уже всё скачано (или файл больше ожидаемого) — проверим.
            c.disconnect();
            return verify(part, target, expectedSha, expectedSize, listener, cancel);
        }
        if (code != 200 && code != 206) {
            c.disconnect();
            throw new IOException("HTTP " + code + " " + c.getResponseMessage());
        }

        boolean append = (code == 206) && offset > 0;
        if (!append) offset = 0;

        long contentLength = c.getContentLengthLong();
        long total = expectedSize > 0
                ? expectedSize
                : (contentLength > 0 ? offset + contentLength : -1);

        listener.onStatus(append ? "Докачка с " + human(offset) : "Загрузка");

        long startTime = System.currentTimeMillis();
        long startBytes = offset;
        long lastNotify = 0;
        long done = offset;

        try (InputStream in = c.getInputStream();
             FileOutputStream os = new FileOutputStream(part, append)) {
            byte[] buf = new byte[262144];
            int n;
            while ((n = in.read(buf)) > 0) {
                if (cancel != null && cancel.get()) {
                    os.flush();
                    listener.onStatus("Отменено");
                    c.disconnect();
                    return false;
                }
                os.write(buf, 0, n);
                done += n;

                long now = System.currentTimeMillis();
                if (now - lastNotify >= 350) {
                    long dt = Math.max(1, now - startTime);
                    long speed = (done - startBytes) * 1000L / dt;
                    listener.onDownloadProgress(done, total, speed);
                    lastNotify = now;
                }
            }
            os.flush();
        } finally {
            c.disconnect();
        }

        listener.onDownloadProgress(done, total, 0);
        return verify(part, target, expectedSha, expectedSize, listener, cancel);
    }

    private static boolean verify(File part, File target, String expectedSha,
                                  long expectedSize, Listener listener,
                                  AtomicBoolean cancel) throws Exception {
        if (!part.isFile()) throw new IOException("нет файла " + part);

        if (expectedSize > 0 && part.length() != expectedSize) {
            part.delete();
            throw new IOException("размер архива " + part.length() + " != " + expectedSize);
        }

        listener.onStatus("Проверка sha256 архива");
        String sha = sha256WithProgress(part, listener, cancel);
        if (!expectedSha.equalsIgnoreCase(sha)) {
            part.delete();
            throw new IOException("sha256 архива не совпал: " + sha);
        }

        if (target.exists()) target.delete();
        if (!part.renameTo(target)) throw new IOException("не удалось переименовать архив");
        return true;
    }

    private static String sha256WithProgress(File f, Listener listener,
                                             AtomicBoolean cancel) throws Exception {
        try (FileInputStream in = new FileInputStream(f)) {
            MessageDigest md = MessageDigest.getInstance("SHA-256");
            byte[] buf = new byte[262144];
            long size = Math.max(1, f.length());
            long done = 0;
            int last = -1;
            int n;
            while ((n = in.read(buf)) > 0) {
                if (cancel != null && cancel.get()) throw new IOException("отменено");
                md.update(buf, 0, n);
                done += n;
                int p = (int) (done * 100 / size);
                if (p != last) {
                    listener.onVerifyProgress(p);
                    last = p;
                }
            }
            return HashUtil.hex(md.digest());
        }
    }

    public static String human(long b) {
        if (b < 0) return "?";
        double kb = b / 1024.0;
        if (kb < 1024) return String.format("%.0f КБ", kb);
        double mb = kb / 1024.0;
        if (mb < 1024) return String.format("%.1f МБ", mb);
        return String.format("%.2f ГБ", mb / 1024.0);
    }
}
