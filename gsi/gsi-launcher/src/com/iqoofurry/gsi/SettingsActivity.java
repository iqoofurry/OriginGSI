package com.iqoofurry.gsi;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.view.View;
import android.view.animation.AccelerateInterpolator;
import android.view.animation.DecelerateInterpolator;
import android.widget.Button;
import android.widget.ImageButton;
import android.widget.TextView;
import android.widget.Toast;

import java.io.File;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Настройки: место, размер userdata, очистка данных/образов, экспорт логов. */
public class SettingsActivity extends Activity {

    private final ExecutorService executor = Executors.newSingleThreadExecutor();
    private final Map<String, String> status = new HashMap<>();

    private TextView tvStorage;
    private TextView tvVersion;
    private TextView size16;
    private TextView size24;
    private TextView size32;
    private int selectedGb = 16;
    private GsiInfo info;
    private View settingsDim;
    private View settingsPanel;
    private boolean closing;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_settings);

        tvStorage = findViewById(R.id.tv_storage);
        tvVersion = findViewById(R.id.tv_version);
        size16 = findViewById(R.id.size_16);
        size24 = findViewById(R.id.size_24);
        size32 = findViewById(R.id.size_32);
        settingsDim = findViewById(R.id.settings_dim);
        settingsPanel = findViewById(R.id.settings_panel);
        ImageButton back = findViewById(R.id.btn_back);

        settingsPanel.post(new Runnable() {
            @Override
            public void run() {
                int h = settingsPanel.getHeight();
                if (h <= 0) h = getResources().getDisplayMetrics().heightPixels;
                settingsPanel.setTranslationY(h);
                settingsDim.setAlpha(0f);
                settingsPanel.animate().translationY(0f)
                        .setDuration(280)
                        .setInterpolator(new DecelerateInterpolator())
                        .start();
                settingsDim.animate().alpha(1f)
                        .setDuration(220)
                        .start();
            }
        });

        back.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                closeSettings();
            }
        });

        try {
            info = GsiInfo.load(this);
        } catch (Exception e) {
            info = new GsiInfo();
        }
        String appVersion = "";
        try {
            appVersion = getPackageManager().getPackageInfo(getPackageName(), 0).versionName;
        } catch (Exception ignored) {
        }
        tvVersion.setText("OriginGSI " + (appVersion == null ? "" : appVersion)
                + " • userspace GSI");

        View.OnClickListener sizeClick = new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                int gb = v == size24 ? 24 : (v == size32 ? 32 : 16);
                setUserdataSize(gb);
            }
        };
        size16.setOnClickListener(sizeClick);
        size24.setOnClickListener(sizeClick);
        size32.setOnClickListener(sizeClick);

        findViewById(R.id.btn_wipe).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                confirmWipe();
            }
        });
        findViewById(R.id.btn_delete).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                confirmDelete();
            }
        });
        findViewById(R.id.btn_export).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                exportLogs();
            }
        });
    }

    @Override
    protected void onResume() {
        super.onResume();
        refresh();
    }

    @Override
    public void onBackPressed() {
        closeSettings();
    }

    private void closeSettings() {
        if (closing) return;
        closing = true;
        int h = settingsPanel.getHeight();
        if (h <= 0) h = getResources().getDisplayMetrics().heightPixels;
        settingsPanel.animate().translationY(h)
                .setDuration(240)
                .setInterpolator(new AccelerateInterpolator())
                .withEndAction(new Runnable() {
                    @Override
                    public void run() {
                        overridePendingTransition(0, 0);
                        finish();
                    }
                })
                .start();
        settingsDim.animate().alpha(0f).setDuration(200).start();
    }

    // ------------------------------------------------------------- status

    private void refresh() {
        executor.execute(new Runnable() {
            @Override
            public void run() {
                final Map<String, String> m = collectStatus();
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        status.clear();
                        status.putAll(m);
                        render();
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
            m.put("root", "");
        }
        return m;
    }

    private void render() {
        if (info == null) return;

        long freeKb = num(status.get("free_kb"));
        StringBuilder b = new StringBuilder();
        b.append("Свободно в /data: ")
                .append(freeKb > 0 ? GsiDownloader.human(freeKb * 1024L) : "?");

        long imagesKb = 0;
        for (GsiInfo.SystemInfo s : info.systems) {
            String key = s.id.replace('-', '_');
            long kb = num(status.get("img_" + key + "_dir_kb"));
            imagesKb += kb;
            b.append("\n").append(s.title()).append(": ")
                    .append(kb > 0 ? GsiDownloader.human(kb * 1024L) : "не скачан");
        }
        b.append("\nСкачанные образы: ")
                .append(imagesKb > 0 ? GsiDownloader.human(imagesKb * 1024L) : "0");

        String uname = str(status.get("userdata_name"));
        long udUsed = num(status.get("userdata_used_kb"));
        long udSize = num(status.get("userdata_size"));
        b.append("\nДанные гостя");
        if (uname.length() > 0) b.append(" (").append(uname.replace("userdata-", "")).append(")");
        b.append(": ");
        if (udSize > 0) {
            b.append(GsiDownloader.human(udUsed * 1024L))
                    .append(" / ").append(GsiDownloader.human(udSize));
        } else {
            b.append("ещё не созданы");
        }
        tvStorage.setText(b.toString());

        long target = num(status.get("userdata_target_gb"));
        selectedGb = target == 24 || target == 32 ? (int) target : 16;
        updateSizeChips();
    }

    private void updateSizeChips() {
        TextView[] all = {size16, size24, size32};
        int[] vals = {16, 24, 32};
        for (int i = 0; i < all.length; i++) {
            boolean on = vals[i] == selectedGb;
            all[i].setBackground(on
                    ? roundRect(0x3A167C80, 50, 0x99167C80, 1)
                    : roundRect(0x00000000, 50, 0xFF2A2F3A, 1));
            all[i].setTextColor(on ? getColorCompat(R.color.text)
                    : getColorCompat(R.color.text_muted));
        }
    }

    // ------------------------------------------------------------ actions

    private void setUserdataSize(final int gb) {
        executor.execute(new Runnable() {
            @Override
            public void run() {
                RootShell.Result r = RootShell.run(
                        "mkdir -p " + Pipeline.STAGE + " && printf '%s\\n' " + gb
                                + " > " + Pipeline.STAGE + "/userdata_size_gb", 20);
                final boolean ok = r.code == 0;
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        if (ok) {
                            selectedGb = gb;
                            updateSizeChips();
                        }
                        refresh();
                    }
                });
            }
        });
    }

    private void confirmWipe() {
        new AlertDialog.Builder(this)
                .setTitle("Точно очистить данные гостя?")
                .setMessage("Все приложения и настройки внутри GSI будут удалены. "
                        + "Стоковые данные OriginOS не затрагиваются.")
                .setNegativeButton("Отмена", null)
                .setPositiveButton("Очистить", (d, w) -> doWipe())
                .show();
    }

    private void doWipe() {
        toast("Очищаю данные гостя…");
        executor.execute(new Runnable() {
            @Override
            public void run() {
                RootShell.Result r = RootShell.run(
                        "sh " + Pipeline.STAGE + "/apk_wipe_data.sh", 180);
                final boolean ok = r.code == 0 && r.all().contains("WIPE_OK");
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        toast(ok ? "Данные гостя очищены" : "Не удалось очистить: " + r.all());
                        refresh();
                    }
                });
            }
        });
    }

    private void confirmDelete() {
        new AlertDialog.Builder(this)
                .setTitle("Удалить скачанные образы?")
                .setMessage("Будут удалены все system.raw и кэш архивов. "
                        + "Гостевые данные (userdata) останутся. "
                        + "Образы можно скачать снова.")
                .setNegativeButton("Отмена", null)
                .setPositiveButton("Удалить", (d, w) -> doDelete())
                .show();
    }

    private void doDelete() {
        toast("Удаляю образы…");
        executor.execute(new Runnable() {
            @Override
            public void run() {
                RootShell.Result r = RootShell.run(
                        "rm -rf " + Pipeline.STAGE + "/images "
                                + Pipeline.STAGE + "/system.raw "
                                + Pipeline.STAGE + "/system.raw.part "
                                + Pipeline.STAGE + "/.image_verified", 120);
                File[] cached = getCacheDir().listFiles();
                if (cached != null) {
                    for (File f : cached) {
                        String n = f.getName();
                        if (n.startsWith("gsi-") && n.endsWith(".7z")) f.delete();
                    }
                }
                final boolean ok = r.code == 0;
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        toast(ok ? "Образы удалены" : "Не удалось удалить образы");
                        refresh();
                    }
                });
            }
        });
    }

    private void exportLogs() {
        toast("Собираю логи…");
        executor.execute(new Runnable() {
            @Override
            public void run() {
                RootShell.Result r = RootShell.run(
                        "sh " + Pipeline.STAGE + "/apk_export_logs.sh", 300);
                String path = "";
                for (String line : r.all().split("\n")) {
                    if (line.startsWith("EXPORT_OK ")) {
                        path = line.substring("EXPORT_OK ".length()).trim();
                        break;
                    }
                }
                final String p = path;
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        if (p.length() > 0) {
                            toast("Логи: " + p);
                        } else {
                            toast("Не удалось собрать логи: " + r.all());
                        }
                    }
                });
            }
        });
    }

    // ------------------------------------------------------------- utils

    private int getColorCompat(int res) {
        return getResources().getColor(res, getTheme());
    }

    private GradientDrawable roundRect(int color, int radiusDp, int strokeColor, int strokeDp) {
        float d = getResources().getDisplayMetrics().density;
        GradientDrawable g = new GradientDrawable();
        g.setShape(GradientDrawable.RECTANGLE);
        g.setColor(color);
        g.setCornerRadius(radiusDp * d);
        if (strokeColor != 0) g.setStroke(Math.max(1, Math.round(strokeDp * d)), strokeColor);
        return g;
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

    private void toast(String s) {
        Toast.makeText(this, s, Toast.LENGTH_LONG).show();
    }
}
