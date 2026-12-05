package com.iqoofurry.gsi;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.widget.ArrayAdapter;
import android.widget.Button;
import android.widget.CheckBox;
import android.widget.ProgressBar;
import android.widget.Spinner;
import android.widget.TextView;
import android.widget.Toast;

import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public class MainActivity extends Activity {

    private static final String PREFS = "gsi";
    private static final String PREF_AUTOROT = "autorot";
    private static final String PREF_WIPE = "wipe";

    private final ExecutorService executor = Executors.newSingleThreadExecutor();
    private final Handler ui = new Handler(Looper.getMainLooper());

    private TextView headerSub;
    private TextView sysStatus;
    private TextView sysDetail;
    private TextView imgStatus;
    private TextView imgDetail;
    private TextView sessStatus;
    private TextView sessDetail;
    private TextView progressText;
    private TextView logView;
    private ProgressBar progress;
    private Button btnPrepare;
    private Button btnCancel;
    private Button btnDelete;
    private Button btnStart;
    private Button btnReturn;
    private Button btnLog;
    private Spinner spinner;
    private CheckBox checkWipe;

    private GsiInfo info;
    private final Map<String, String> status = new HashMap<>();
    private boolean refreshing = false;

    private final Pipeline.Listener pipelineListener = new Pipeline.Listener() {
        @Override
        public void onPipelineChanged() {
            ui.post(new Runnable() {
                @Override
                public void run() {
                    renderPipeline();
                }
            });
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_main);

        headerSub = findViewById(R.id.header_sub);
        sysStatus = findViewById(R.id.sys_status);
        sysDetail = findViewById(R.id.sys_detail);
        imgStatus = findViewById(R.id.img_status);
        imgDetail = findViewById(R.id.img_detail);
        sessStatus = findViewById(R.id.sess_status);
        sessDetail = findViewById(R.id.sess_detail);
        progressText = findViewById(R.id.progress_text);
        logView = findViewById(R.id.log_view);
        progress = findViewById(R.id.progress);
        btnPrepare = findViewById(R.id.btn_prepare);
        btnCancel = findViewById(R.id.btn_cancel);
        btnDelete = findViewById(R.id.btn_delete);
        btnStart = findViewById(R.id.btn_start);
        btnReturn = findViewById(R.id.btn_return);
        btnLog = findViewById(R.id.btn_refresh_log);
        spinner = findViewById(R.id.spinner_autorot);
        checkWipe = findViewById(R.id.check_wipe);

        try {
            info = GsiInfo.load(this);
        } catch (Exception e) {
            info = new GsiInfo();
            toast("gsi.json: " + e.getMessage());
        }

        setupSpinner();
        setupButtons();

        if (Build.VERSION.SDK_INT >= 33) {
            if (checkSelfPermission("android.permission.POST_NOTIFICATIONS")
                    != PackageManager.PERMISSION_GRANTED) {
                requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"}, 1);
            }
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        Pipeline.addListener(pipelineListener);
        renderPipeline();
        refreshStatus();
        refreshLog();
    }

    @Override
    protected void onPause() {
        Pipeline.removeListener(pipelineListener);
        super.onPause();
    }

    private void setupSpinner() {
        String[] items = {"Выкл", "10 минут", "30 минут", "60 минут"};
        ArrayAdapter<String> a = new ArrayAdapter<>(this,
                android.R.layout.simple_spinner_item, items);
        a.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item);
        spinner.setAdapter(a);

        int idx = getPreferences().getInt(PREF_AUTOROT, 0);
        if (idx < 0 || idx >= items.length) idx = 0;
        spinner.setSelection(idx);
        checkWipe.setChecked(getPreferences().getBoolean(PREF_WIPE, false));
    }

    private SharedPreferences getPreferences() {
        return getSharedPreferences(PREFS, MODE_PRIVATE);
    }

    private int autoReturnSeconds() {
        switch (spinner.getSelectedItemPosition()) {
            case 1: return 600;
            case 2: return 1800;
            case 3: return 3600;
            default: return 0;
        }
    }

    private void setupButtons() {
        btnPrepare.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                startPrepare();
            }
        });
        btnCancel.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Pipeline.cancel();
                toast("Отмена: загрузка остановится, докачка продолжится при следующем запуске");
            }
        });
        btnDelete.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                confirmDelete();
            }
        });
        btnStart.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                confirmStart();
            }
        });
        btnReturn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                doReturn();
            }
        });
        btnLog.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                refreshLog();
            }
        });
    }

    // ---------------------------------------------------------------- status

    private void refreshStatus() {
        if (refreshing) return;
        refreshing = true;
        executor.execute(new Runnable() {
            @Override
            public void run() {
                final Map<String, String> m = collectStatus();
                ui.post(new Runnable() {
                    @Override
                    public void run() {
                        refreshing = false;
                        status.clear();
                        status.putAll(m);
                        renderStatus();
                    }
                });
            }
        });
    }

    private Map<String, String> collectStatus() {
        Map<String, String> m = new HashMap<>();
        RootShell.Result r = RootShell.run("sh " + Pipeline.STAGE + "/apk_status.sh", 30);
        if (r.code == 0 && r.all().contains("root=")) {
            for (String line : r.all().split("\n")) {
                int i = line.indexOf('=');
                if (i > 0) m.put(line.substring(0, i).trim(), line.substring(i + 1).trim());
            }
        } else {
            // Payload ещё не установлен — минимальный набор.
            RootShell.Result id = RootShell.run("id -u", 12);
            m.put("root", id.code == 0 ? id.out.trim() : "");
            RootShell.Result abi = RootShell.run("getprop ro.product.cpu.abi", 12);
            m.put("arch", abi.out.trim());
            RootShell.Result df = RootShell.run("df -k /data/local/tmp", 15);
            long freeKb = 0;
            for (String line : df.out.split("\n")) {
                String[] p = line.trim().split("\\s+");
                if (p.length >= 4 && p[3].matches("\\d+")) freeKb = Long.parseLong(p[3]);
            }
            m.put("free_kb", String.valueOf(freeKb));
            m.put("image_present", "0");
            m.put("image_size", "0");
            m.put("image_verified", "");
            m.put("host_ui", "1");
        }
        return m;
    }

    private void renderStatus() {
        boolean root = "0".equals(status.get("root"));
        String arch = str(status.get("arch"));
        long freeKb = num(status.get("free_kb"));
        long imageSize = num(status.get("image_size"));
        String marker = str(status.get("image_verified"));
        boolean imagePresent = "1".equals(status.get("image_present")) || imageSize > 0;
        boolean imageOk = info != null && info.imageSize > 0
                && imageSize == info.imageSize
                && info.imageSha256.equalsIgnoreCase(marker);

        if (root) {
            sysStatus.setText("Root: есть");
            setColor(sysStatus, R.color.ok);
        } else {
            sysStatus.setText("Root: нет");
            setColor(sysStatus, R.color.err);
        }
        String free = freeKb > 0 ? GsiDownloader.human(freeKb * 1024L) : "?";
        sysDetail.setText(arch + " • свободно " + free + " в /data");

        if (imageOk) {
            imgStatus.setText("Образ проверен");
            setColor(imgStatus, R.color.ok);
        } else if (imagePresent) {
            imgStatus.setText(imageSize > 0 ? "Образ не проверен" : "Образ повреждён");
            setColor(imgStatus, R.color.warn);
        } else {
            imgStatus.setText("Образ не скачан");
            setColor(imgStatus, R.color.text_dim);
        }
        StringBuilder d = new StringBuilder();
        d.append("LineageOS 23.2 • 2026-05-24 • VANILLA EXT4");
        if (imageSize > 0) d.append("\nРазмер: ").append(GsiDownloader.human(imageSize));
        long userdataUsedKb = num(status.get("userdata_used_kb"));
        if ("1".equals(str(status.get("userdata_present")))) {
            d.append("\nГостевые данные: ")
                    .append(GsiDownloader.human(userdataUsedKb * 1024L))
                    .append(" из 16 ГиБ");
        }
        if (!imageOk) d.append("\nБудет скачан с SourceForge и проверен по sha256.");
        imgDetail.setText(d.toString());

        btnDelete.setEnabled(imagePresent && !Pipeline.running);
        btnPrepare.setEnabled(root && !Pipeline.running);
        btnPrepare.setText(imagePresent ? "Проверить / переустановить" : getString(R.string.btn_prepare));
        btnStart.setEnabled(root && imageOk && !Pipeline.running);

        renderSession();

        boolean hostUi = "1".equals(status.get("host_ui"));
        headerSub.setText("GSI Launcher • " + (hostUi ? "OriginOS" : "гость/неизвестно"));
    }

    private void renderSession() {
        long start = num(status.get("session_start"));
        long end = num(status.get("session_end"));
        String reason = str(status.get("session_reason"));
        boolean active = "1".equals(status.get("active_guest")) && end == 0;

        if (start <= 0) {
            sessStatus.setText("Не запускалась");
            setColor(sessStatus, R.color.text_dim);
            sessDetail.setText("Выход из гостя: Vol Up + Vol Down 2 секунды.");
            return;
        }

        if (end >= start) {
            sessStatus.setText("Завершена");
            setColor(sessStatus, R.color.text);
            sessDetail.setText("Длительность: " + duration(end - start)
                    + "\nПричина: " + reasonText(reason));
        } else if (active) {
            sessStatus.setText("Сессия активна (метка)");
            setColor(sessStatus, R.color.warn);
            sessDetail.setText("Начало: " + dateTime(start)
                    + "\nЕсли host уже вернулся, сессия завершилась нештатно.");
        } else {
            sessStatus.setText("Завершена без метки");
            setColor(sessStatus, R.color.warn);
            sessDetail.setText("Начало: " + dateTime(start)
                    + "\nВыход: Vol Up + Vol Down 2 секунды.");
        }
    }

    private String reasonText(String reason) {
        if (reason == null || reason.length() == 0) return "вручную / кнопки";
        if ("timeout".equals(reason)) return "авто-возврат по таймеру";
        if ("vol_chord".equals(reason)) return "Vol Up + Vol Down";
        if (reason.startsWith("boot not completed")) return "сбой загрузки гостя";
        if (reason.startsWith("guest system_server not started")) return "контейнер не запустился";
        if (reason.startsWith("system_server restarted")) return "перезапуски system_server";
        if (reason.startsWith("battery")) return "низкий заряд (" + reason.substring(8) + ")";
        return reason;
    }

    // -------------------------------------------------------------- pipeline

    private void startPrepare() {
        if (!RootShell.isRoot()) {
            toast("Нет root: подготовка невозможна");
            return;
        }
        if (Pipeline.running) {
            toast("Подготовка уже идёт");
            return;
        }
        Intent i = new Intent(this, PipelineService.class);
        i.setAction(PipelineService.ACTION_PREPARE);
        if (Build.VERSION.SDK_INT >= 26) startForegroundService(i);
        else startService(i);
        ui.postDelayed(new Runnable() {
            @Override
            public void run() {
                renderPipeline();
            }
        }, 300);
    }

    private void renderPipeline() {
        boolean running = Pipeline.running;
        if (running) {
            progress.setVisibility(View.VISIBLE);
            progressText.setVisibility(View.VISIBLE);
            if (Pipeline.percent >= 0) {
                progress.setIndeterminate(false);
                progress.setProgress(Pipeline.percent);
            } else {
                progress.setIndeterminate(true);
            }
            StringBuilder t = new StringBuilder(Pipeline.step);
            if (Pipeline.status != null && Pipeline.status.length() > 0) {
                t.append(" • ").append(Pipeline.status);
            }
            if (Pipeline.total > 0) {
                t.append("\n").append(GsiDownloader.human(Pipeline.done))
                        .append(" / ").append(GsiDownloader.human(Pipeline.total));
                if (Pipeline.speed > 0) t.append(" • ").append(GsiDownloader.human(Pipeline.speed)).append("/с");
            }
            progressText.setText(t.toString());
            btnPrepare.setEnabled(false);
            btnCancel.setVisibility(View.VISIBLE);
            btnStart.setEnabled(false);
            logView.setText(Pipeline.logText());
        } else {
            progress.setVisibility(View.GONE);
            progressText.setVisibility(View.GONE);
            btnCancel.setVisibility(View.GONE);
            if (Pipeline.success || (Pipeline.error != null && Pipeline.error.length() > 0)) {
                String text = Pipeline.success ? "Подготовка завершена" : "Ошибка: " + Pipeline.error;
                toast(text);
                if (Pipeline.logText().length() > 0) logView.setText(Pipeline.logText());
                refreshStatus();
            }
        }
    }

    // ---------------------------------------------------------------- actions

    private void confirmDelete() {
        new AlertDialog.Builder(this)
                .setTitle("Удалить образ?")
                .setMessage("Будет удалён /data/local/tmp/z9_stage/system.raw. "
                        + "Гостевые данные не затрагиваются.")
                .setNegativeButton("Отмена", null)
                .setPositiveButton("Удалить", (d, w) -> {
                    executor.execute(() -> {
                        RootShell.Result r = RootShell.run(
                                "rm -f " + Pipeline.STAGE + "/system.raw "
                                        + Pipeline.STAGE + "/system.raw.part "
                                        + Pipeline.STAGE + "/.image_verified", 60);
                        ui.post(() -> {
                            toast(r.code == 0 ? "Образ удалён" : "Не удалось удалить");
                            refreshStatus();
                        });
                    });
                })
                .show();
    }

    private void confirmStart() {
        if (!"0".equals(status.get("root"))) {
            toast("Нет root");
            return;
        }
        long imageSize = num(status.get("image_size"));
        boolean imageOk = info != null && info.imageSize > 0
                && imageSize == info.imageSize
                && info.imageSha256.equalsIgnoreCase(str(status.get("image_verified")));
        if (!imageOk) {
            toast("Сначала скачайте и проверьте образ");
            return;
        }

        int battery = (int) num(status.get("battery"));
        if (battery > 0 && battery < 10) {
            new AlertDialog.Builder(this)
                    .setTitle("Слишком низкий заряд")
                    .setMessage("Батарея: " + battery + "%.\n\n"
                            + "Для запуска LineageOS нужно минимум 10%. Иначе "
                            + "watchdog вернёт host почти сразу, и вы увидите "
                            + "чёрный экран.\n\nЗарядите телефон и попробуйте снова.")
                    .setPositiveButton("Понятно", null)
                    .show();
            return;
        }
        long freeKb = num(status.get("free_kb"));
        StringBuilder msg = new StringBuilder();
        msg.append("✓ Root\n✓ Образ проверен по sha256\n");
        msg.append(battery > 0 ? "✓ Заряд " + battery + "%" : "• Заряд неизвестен");
        msg.append("\n• Свободно ").append(freeKb > 0 ? GsiDownloader.human(freeKb * 1024L) : "?");
        msg.append("\n\nЭкран перейдёт в LineageOS, приложение закроется.");
        msg.append("\nВыход: Vol Up + Vol Down 2 секунды.");
        if (autoReturnSeconds() == 0) {
            msg.append("\nАвто-возврат выключен (только при сбое).");
        } else {
            msg.append("\nАвто-возврат через ").append(autoReturnSeconds() / 60).append(" мин.");
        }
        if (checkWipe.isChecked()) {
            msg.append("\n\nВНИМАНИЕ: гостевые данные будут сброшены.");
        }
        if (battery > 0 && battery < 10) {
            msg.append("\n\nНизкий заряд: watchdog вернёт host при <5%.");
        }

        new AlertDialog.Builder(this)
                .setTitle("Запустить LineageOS?")
                .setMessage(msg.toString())
                .setNegativeButton("Отмена", null)
                .setPositiveButton("Запустить", (d, w) -> launchSession())
                .show();
    }

    private void launchSession() {
        final int secs = autoReturnSeconds();
        final boolean wipe = checkWipe.isChecked();
        getPreferences().edit()
                .putInt(PREF_AUTOROT, spinner.getSelectedItemPosition())
                .putBoolean(PREF_WIPE, wipe)
                .putLong("launch_time", System.currentTimeMillis())
                .apply();

        toast("Запуск сессии…");
        executor.execute(() -> {
            // Сначала синхронизируем скрипты с текущим APK. Иначе после
            // обновления приложения stage запускал бы старую логику.
            try {
                Pipeline.syncPayload(MainActivity.this);
            } catch (Exception e) {
                ui.post(() -> toast("Не удалось обновить скрипты: " + e.getMessage()));
                return;
            }
            if (wipe) {
                RootShell.Result wr = RootShell.run("sh " + Pipeline.STAGE + "/apk_wipe_data.sh", 120);
                if (wr.code != 0) {
                    ui.post(() -> toast("Сброс данных не удался"));
                    return;
                }
            }
            String cmd = "cd " + Pipeline.STAGE
                    + " && AUTO_RETURN_SEC=" + secs
                    + " setsid sh start_bg.sh </dev/null >/dev/null 2>&1 &";
            RootShell.Result r = RootShell.run(cmd, 25);
            ui.post(() -> {
                if (r.code == 0) {
                    toast("Сессия запускается. Экран скоро переключится.");
                } else {
                    toast("Не удалось запустить: " + r.all());
                }
            });
        });
    }

    private void doReturn() {
        new AlertDialog.Builder(this)
                .setTitle("Вернуть OriginOS?")
                .setMessage("Будет выполнен 50_return.sh: остановка контейнера и "
                        + "восстановление host UI.")
                .setNegativeButton("Отмена", null)
                .setPositiveButton("Вернуть", (d, w) -> {
                    toast("Возврат host…");
                    executor.execute(() -> {
                        RootShell.Result r = RootShell.run(
                                "sh " + Pipeline.STAGE + "/50_return.sh", 180);
                        ui.post(() -> {
                            toast(r.code == 0 ? "Возврат выполнен" : "Возврат с ошибкой");
                            refreshStatus();
                        });
                    });
                })
                .show();
    }

    private void refreshLog() {
        executor.execute(() -> {
            RootShell.Result r = RootShell.run(
                    "tail -n 80 " + Pipeline.STAGE + "/data/run.log 2>/dev/null; "
                            + "echo '--- watchdog ---'; "
                            + "tail -n 30 " + Pipeline.STAGE + "/data/watchdog.log 2>/dev/null; "
                            + "echo '--- return ---'; "
                            + "tail -n 60 " + Pipeline.STAGE + "/data/return.log 2>/dev/null; "
                            + "echo '--- volpanic ---'; "
                            + "tail -n 30 " + Pipeline.STAGE + "/data/volpanic.log 2>/dev/null", 30);
            String text = r.out != null && r.out.length() > 0 ? r.out : "Журнал пуст";
            final String trimmed = trim(text, 50000);
            ui.post(() -> logView.setText(trimmed));
        });
    }

    // ---------------------------------------------------------------- utils

    private void setColor(TextView v, int colorRes) {
        v.setTextColor(getResources().getColor(colorRes, getTheme()));
    }

    private static String str(String s) {
        return s == null ? "" : s;
    }

    private static long num(String s) {
        try {
            return Long.parseLong(str(s).trim());
        } catch (Exception e) {
            return 0;
        }
    }

    private static String duration(long sec) {
        if (sec < 0) sec = 0;
        long h = sec / 3600;
        long m = (sec % 3600) / 60;
        long s = sec % 60;
        if (h > 0) return h + " ч " + m + " мин";
        if (m > 0) return m + " мин " + s + " с";
        return s + " с";
    }

    private static String dateTime(long epochSec) {
        try {
            java.text.SimpleDateFormat f =
                    new java.text.SimpleDateFormat("dd.MM.yyyy HH:mm", java.util.Locale.getDefault());
            return f.format(new java.util.Date(epochSec * 1000L));
        } catch (Exception e) {
            return String.valueOf(epochSec);
        }
    }

    private static String trim(String s, int max) {
        if (s == null) return "";
        return s.length() <= max ? s : s.substring(s.length() - max);
    }

    private void toast(String s) {
        Toast.makeText(this, s, Toast.LENGTH_LONG).show();
    }
}
