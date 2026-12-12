package com.iqoofurry.gsi;

import android.content.Context;
import android.util.Log;

import java.io.File;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.atomic.AtomicBoolean;

/** Состояние и выполнение подготовки GSI (скачивание, payload, распаковка). */
public final class Pipeline {

    public static final String STAGE = GsiInfo.STAGE;

    public interface Listener {
        void onPipelineChanged();
    }

    private static final CopyOnWriteArrayList<Listener> LISTENERS = new CopyOnWriteArrayList<>();
    private static final StringBuilder LOG = new StringBuilder();
    private static final AtomicBoolean CANCEL = new AtomicBoolean(false);

    public static volatile boolean running = false;
    public static volatile boolean success = false;
    public static volatile String systemId = "";
    public static volatile String step = "";
    public static volatile String status = "";
    public static volatile String error = "";
    public static volatile int percent = -1;
    public static volatile long done = 0;
    public static volatile long total = 0;
    public static volatile long speed = 0;

    private Pipeline() {}

    public static void addListener(Listener l) {
        if (l != null && !LISTENERS.contains(l)) LISTENERS.add(l);
    }

    public static void removeListener(Listener l) {
        LISTENERS.remove(l);
    }

    public static void cancel() {
        CANCEL.set(true);
    }

    public static String logText() {
        synchronized (LOG) {
            return LOG.toString();
        }
    }

    public static void logLine(String s) {
        Log.i("GSILauncher", s);
        synchronized (LOG) {
            LOG.append(s);
            if (LOG.length() > 0 && LOG.charAt(LOG.length() - 1) != '\n') LOG.append('\n');
        }
        changed();
    }

    private static void resetLog() {
        synchronized (LOG) {
            LOG.setLength(0);
        }
    }

    private static void changed() {
        for (Listener l : LISTENERS) {
            try {
                l.onPipelineChanged();
            } catch (Exception ignored) {
            }
        }
    }

    private static void setStep(String s) {
        step = s;
        status = "";
        percent = -1;
        done = 0;
        total = 0;
        speed = 0;
        logLine("== " + s);
        changed();
    }

    private static String q(String s) {
        return "'" + s.replace("'", "'\\''") + "'";
    }

    private static void require(boolean ok, String msg) throws Exception {
        if (!ok) throw new Exception(msg);
    }

    /** Полный цикл подготовки выбранной системы. Вызывается из PipelineService. */
    public static void runPrepare(Context context, String requestedSystem) {
        running = true;
        success = false;
        error = "";
        systemId = requestedSystem == null ? "" : requestedSystem;
        CANCEL.set(false);
        resetLog();
        changed();

        try {
            setStep("Проверка root");
            require(RootShell.isRoot(), "root недоступен (нужен su)");

            GsiInfo info = GsiInfo.load(context);
            GsiInfo.SystemInfo sys = info.find(systemId);
            require(sys != null, "неизвестная система: " + systemId);
            logLine("Система " + sys.title() + ", образ " + sys.imageName);
            final String sysId = sys.id;
            final String imageDir = STAGE + "/images/" + sysId;
            final String imagePath = imageDir + "/system.raw";
            final String markerPath = imageDir + "/.image_verified";

            setStep("Распаковка payload из APK");
            AssetInstaller.extractAll(context, new AssetInstaller.ProgressSink() {
                @Override
                public void onPayloadFile(int d, int t, String asset) {
                    percent = t > 0 ? d * 100 / t : -1;
                    status = "payload: " + asset;
                    changed();
                }
            });

            setStep("Установка payload в stage");
            // ВАЖНО: скрипт установки запускаем из кэша приложения, а не из
            // stage. На чистом устройстве (или после очистки /data/local/tmp)
            // stage ещё не существует, и sh вернул бы 127.
            String cacheDir = context.getCacheDir().getAbsolutePath();
            String installScript = cacheDir + "/scripts/apk_install_payload.sh";
            RootShell.Result inst = RootShell.run(
                    "sh " + q(installScript) + " " + q(cacheDir), 900);
            logLine(inst.all());
            require(inst.code == 0 && inst.all().contains("INSTALL_OK"),
                    "установка payload не удалась (код " + inst.code + ")");

            setStep("Проверка образа");
            long imgSize = Long.parseLong(firstLine(RootShell.run(
                    "stat -c%s " + q(imagePath), 15).out, "0"));
            String marker = firstLine(RootShell.run(
                    "cat " + q(markerPath), 15).out, "");

            boolean imageOk = sys.imageSize > 0
                    && imgSize == sys.imageSize
                    && sys.imageSha256.equalsIgnoreCase(marker);

            if (!imageOk) {
                // Архивы кэшируются по системе: переключение не сносит уже
                // скачанный образ другой системы.
                File archive = new File(context.getCacheDir(), "gsi-" + sysId + ".7z");

                boolean archiveOk = archive.isFile()
                        && archive.length() == sys.archiveSize
                        && sys.archiveSha256.equalsIgnoreCase(HashUtil.sha256(archive));

                if (!archiveOk) {
                    checkSpace(sys);
                    setStep("Загрузка " + sys.title());
                    if (archive.isFile()) archive.delete();
                    boolean ok = GsiDownloader.download(sys.url, archive,
                            sys.archiveSha256, sys.archiveSize,
                            new GsiDownloader.Listener() {
                                @Override
                                public void onDownloadProgress(long d, long t, long bps) {
                                    done = d;
                                    total = t;
                                    speed = bps;
                                    percent = t > 0 ? (int) Math.min(100, d * 100 / t) : -1;
                                    changed();
                                }

                                @Override
                                public void onVerifyProgress(int p) {
                                    percent = p;
                                    status = "sha256 архива: " + p + "%";
                                    changed();
                                }

                                @Override
                                public void onStatus(String text) {
                                    status = text;
                                    logLine(text);
                                }
                            }, CANCEL);
                    if (!ok) {
                        if (CANCEL.get()) throw new Exception("отменено пользователем");
                        throw new Exception("загрузка не удалась");
                    }
                } else {
                    logLine("Архив уже скачан и проверен");
                }

                setStep("Распаковка и проверка образа");
                String extractScript = context.getCacheDir().getAbsolutePath()
                        + "/scripts/apk_extract_gsi.sh";
                RootShell.Result ex = RootShell.run(
                        "sh " + q(extractScript) + " "
                                + q(archive.getAbsolutePath()) + " "
                                + q(sys.archiveSha256) + " "
                                + q(sys.imageSha256) + " "
                                + q(String.valueOf(sys.imageSize)) + " "
                                + q(sys.imageName) + " "
                                + q(imageDir),
                        3600);
                logLine(ex.all());
                require(ex.code == 0 && ex.all().contains("EXTRACT_OK"),
                        "распаковка образа не удалась (код " + ex.code + ")");

                archive.delete();
            } else {
                logLine("Образ уже распакован и проверен");
            }

            setStep("Готово");
            percent = 100;
            status = "образ проверен";
            success = true;
        } catch (Exception e) {
            error = e.getMessage() != null ? e.getMessage() : e.toString();
            Log.e("GSILauncher", "prepare failed", e);
            logLine("ОШИБКА: " + error);
        } finally {
            running = false;
            changed();
        }
    }

    /**
     * Обновить скрипты в stage из текущего APK. Вызывается перед каждым
     * запуском сессии: после обновления APK кнопка «Запустить» раньше
     * использовала старые скрипты из stage (например, fp_guard из 1.6.2,
     * который гасил fingerprint HAL и приводил к чёрному экрану).
     */
    public static void syncPayload(Context context) throws Exception {
        AssetInstaller.extractAll(context, null);
        String cacheDir = context.getCacheDir().getAbsolutePath();
        String installScript = cacheDir + "/scripts/apk_install_payload.sh";
        RootShell.Result inst = RootShell.run(
                "sh " + q(installScript) + " " + q(cacheDir), 900);
        if (inst.code != 0 || !inst.all().contains("INSTALL_OK")) {
            throw new Exception("обновление скриптов не удалось (код " + inst.code + ")");
        }
    }

    private static void checkSpace(GsiInfo.SystemInfo sys) throws Exception {
        RootShell.Result df = RootShell.run("df -k /data/local/tmp", 20);
        long freeKb = 0;
        for (String line : df.out.split("\n")) {
            String[] p = line.trim().split("\\s+");
            if (p.length >= 4 && p[3].matches("\\d+")) {
                freeKb = Long.parseLong(p[3]);
            }
        }
        long needKb = (sys.archiveSize + sys.imageSize) / 1024L + 300L * 1024L;
        logLine("Свободно " + (freeKb / 1024) + " МБ, нужно ~" + (needKb / 1024) + " МБ");
        require(freeKb == 0 || freeKb >= needKb,
                "недостаточно места: " + (freeKb / 1024) + " МБ");
    }

    private static String firstLine(String s, String def) {
        if (s == null) return def;
        String t = s.trim();
        int i = t.indexOf('\n');
        if (i >= 0) t = t.substring(0, i).trim();
        return t.length() == 0 ? def : t;
    }

    /** Утилита для Activity: короткий список строк. */
    public static List<String> tail(String text, int maxLines) {
        String[] all = text.split("\n");
        List<String> out = new ArrayList<>();
        int start = Math.max(0, all.length - maxLines);
        for (int i = start; i < all.length; i++) out.add(all[i]);
        return out;
    }
}
