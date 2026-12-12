package com.iqoofurry.gsi;

import android.animation.ArgbEvaluator;
import android.animation.ValueAnimator;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.util.DisplayMetrics;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.animation.DecelerateInterpolator;
import android.view.animation.OvershootInterpolator;
import android.widget.Button;
import android.widget.HorizontalScrollView;
import android.widget.ImageButton;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Главный экран: карусель систем, телеметрия и запуск контейнера. */
public class MainActivity extends Activity {

    private final ExecutorService executor = Executors.newSingleThreadExecutor();
    private final Handler ui = new Handler(Looper.getMainLooper());

    private HorizontalScrollView carousel;
    private LinearLayout cardsContainer;
    private TextView rootPill;
    private TextView tabLineage;
    private TextView tabGapps;
    private TextView tabEvox;
    private Button actionBtn;

    private GsiInfo info;
    private final List<Card> cards = new ArrayList<>();
    private final Map<String, String> status = new HashMap<>();
    private int selectedIndex = 0;
    private boolean refreshing = false;
    private boolean finishedNotified = false;
    private boolean logPolling = false;

    /** Текущий цвет акцента, который плавно перетекает между карточками. */
    private int animatedAccent = -1;
    private ValueAnimator accentAnimator;
    /** Пульсация точки в пилюле Root. */
    private ValueAnimator rootPulse;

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

    private final Runnable logPoller = new Runnable() {
        @Override
        public void run() {
            if (!logPolling) return;
            executor.execute(new Runnable() {
                @Override
                public void run() {
                    RootShell.Result r = RootShell.run(
                            "tail -n 80 " + Pipeline.STAGE + "/data/run.log 2>/dev/null", 20);
                    final String text = r.out == null ? "" : r.out;
                    ui.post(new Runnable() {
                        @Override
                        public void run() {
                            Card c = cardBySystem(Pipeline.systemId);
                            if (c != null && text.length() > 0) {
                                c.logText.setText(trim(text, 6000));
                                c.scroll.post(new Runnable() {
                                    @Override
                                    public void run() {
                                        c.scroll.smoothScrollTo(0, c.logText.getBottom());
                                    }
                                });
                            }
                            if (logPolling) ui.postDelayed(logPoller, 3000);
                        }
                    });
                }
            });
        }
    };

    private static final class Card {
        GsiInfo.SystemInfo sys;
        View root;
        TextView badge;
        TextView arch;
        TextView title;
        TextView chip1;
        TextView chip2;
        View glow;
        View logo;
        LinearLayout telemetry;
        ProgressBar progress;
        TextView percent;
        TextView speed;
        TextView size;
        ScrollView scroll;
        TextView logText;
        int accent;
        boolean present;
        boolean ok;
        boolean telemetryShown;
        long imageSize;
    }

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_main);

        carousel = findViewById(R.id.carousel);
        cardsContainer = findViewById(R.id.cards_container);
        rootPill = findViewById(R.id.root_pill);
        tabLineage = findViewById(R.id.tab_lineage);
        tabGapps = findViewById(R.id.tab_gapps);
        tabEvox = findViewById(R.id.tab_evox);
        actionBtn = findViewById(R.id.action_btn);

        try {
            info = GsiInfo.load(this);
        } catch (Exception e) {
            info = new GsiInfo();
            toast("gsi.json: " + e.getMessage());
        }

        buildCards();
        if (!cards.isEmpty()) animatedAccent = cards.get(0).accent;
        setupHeader();
        setupCarousel();
        setupTabs();
        setupAction();
        updateTabs();
        updateAction();
        cardsContainer.post(new Runnable() {
            @Override
            public void run() {
                applyCardTransforms();
            }
        });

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
        resetCardLogos();
        renderPipeline();
        refreshStatus();
        if ("1".equals(status.get("active_guest"))) startLogPolling();
    }

    @Override
    protected void onPause() {
        Pipeline.removeListener(pipelineListener);
        logPolling = false;
        if (rootPulse != null) rootPulse.cancel();
        super.onPause();
    }

    // ------------------------------------------------------------- cards

    private void buildCards() {
        cards.clear();
        cardsContainer.removeAllViews();
        int width = getResources().getDisplayMetrics().widthPixels - dp(64);
        if (width < dp(220)) width = dp(220);

        for (GsiInfo.SystemInfo sys : info.systems) {
            View root = getLayoutInflater().inflate(R.layout.item_system_card, cardsContainer, false);
            LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams) root.getLayoutParams();
            lp.width = width;
            root.setLayoutParams(lp);

            Card c = new Card();
            c.sys = sys;
            c.root = root;
            c.badge = root.findViewById(R.id.card_badge);
            c.arch = root.findViewById(R.id.card_arch);
            c.title = root.findViewById(R.id.card_title);
            c.chip1 = root.findViewById(R.id.card_chip1);
            c.chip2 = root.findViewById(R.id.card_chip2);
            c.glow = root.findViewById(R.id.card_glow);
            c.logo = root.findViewById(R.id.card_logo);
            c.telemetry = root.findViewById(R.id.card_telemetry);
            c.progress = root.findViewById(R.id.card_progress);
            c.percent = root.findViewById(R.id.card_percent);
            c.speed = root.findViewById(R.id.card_speed);
            c.size = root.findViewById(R.id.card_size);
            c.scroll = root.findViewById(R.id.card_terminal);
            c.logText = root.findViewById(R.id.card_log_text);
            c.accent = parseColor(sys.accent, Color.parseColor("#167C80"));

            c.arch.setText(sys.badge);
            c.title.setText(sys.title());
            c.chip1.setText(sys.chip1);
            c.chip2.setText(sys.chip2);
            ((ImageView) c.logo).setImageResource(logoFor(sys.id));
            setupGlow(c);
            c.progress.setProgressTintList(ColorStateList.valueOf(c.accent));
            root.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    int idx = cards.indexOf(c);
                    if (idx >= 0) selectCard(idx, true);
                }
            });

            cardsContainer.addView(root);
            cards.add(c);
        }
        selectedIndex = cards.isEmpty() ? 0 : Math.min(selectedIndex, cards.size() - 1);
    }

    private int logoFor(String id) {
        if ("evox".equals(id)) return R.drawable.ic_logo_evox;
        if ("lineage-gapps".equals(id)) return R.drawable.ic_logo_gapps;
        return R.drawable.ic_logo_lineage;
    }

    /**
     * Круглое свечение под логотипом. Радиус считаем от фактического размера
     * View (половина меньшей стороны), поэтому градиент полностью гаснет
     * внутри границ и не даёт квадратных обрезов сверху/снизу.
     */
    private void setupGlow(Card c) {
        final GradientDrawable glow = new GradientDrawable();
        glow.setShape(GradientDrawable.RECTANGLE);
        glow.setGradientType(GradientDrawable.RADIAL_GRADIENT);
        glow.setGradientCenter(0.5f, 0.5f);
        glow.setColors(new int[]{
                withAlpha(c.accent, 0x66),
                withAlpha(c.accent, 0x33),
                withAlpha(c.accent, 0x00)
        });
        c.glow.setBackground(glow);
        c.glow.addOnLayoutChangeListener(new View.OnLayoutChangeListener() {
            @Override
            public void onLayoutChange(View v, int left, int top, int right, int bottom,
                                       int oldLeft, int oldTop, int oldRight, int oldBottom) {
                float radius = Math.min(v.getWidth(), v.getHeight()) / 2f;
                if (radius > 0f) glow.setGradientRadius(radius);
            }
        });
    }

    private Card cardBySystem(String id) {
        for (Card c : cards) {
            if (c.sys.id.equals(id)) return c;
        }
        return null;
    }

    private Card selectedCard() {
        if (selectedIndex < 0 || selectedIndex >= cards.size()) return null;
        return cards.get(selectedIndex);
    }

    private void setupCarousel() {
        carousel.setOnTouchListener(new View.OnTouchListener() {
            @Override
            public boolean onTouch(View v, MotionEvent event) {
                int action = event.getActionMasked();
                if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL) {
                    carousel.postDelayed(new Runnable() {
                        @Override
                        public void run() {
                            snapToNearest();
                        }
                    }, 140);
                }
                return false;
            }
        });
        carousel.setOnScrollChangeListener(new View.OnScrollChangeListener() {
            @Override
            public void onScrollChange(View v, int x, int y, int oldX, int oldY) {
                updateSelectionFromScroll();
            }
        });
    }

    private void updateSelectionFromScroll() {
        if (cards.isEmpty() || carousel.getWidth() == 0) return;
        applyCardTransforms();
        int center = carousel.getScrollX() + carousel.getWidth() / 2;
        int best = 0;
        int bestDist = Integer.MAX_VALUE;
        for (int i = 0; i < cards.size(); i++) {
            View v = cards.get(i).root;
            int c = v.getLeft() + v.getWidth() / 2;
            int d = Math.abs(c - center);
            if (d < bestDist) {
                bestDist = d;
                best = i;
            }
        }
        if (best != selectedIndex) {
            selectedIndex = best;
            animateAccentTo(cards.get(best).accent);
            updateTabs();
            updateAction();
        }
    }

    /**
     * Живая карусель: боковые карточки чуть уменьшены и затемнены, а логотип
     * внутри получает параллакс-сдвиг в сторону, противоположную движению
     * карточки к центру.
     */
    private void applyCardTransforms() {
        if (cards.isEmpty() || carousel.getWidth() == 0) return;
        float half = carousel.getWidth() / 2f;
        float center = carousel.getScrollX() + half;
        float maxShift = dp(18);

        for (Card c : cards) {
            View v = c.root;
            float cardCenter = v.getLeft() + v.getWidth() / 2f;
            float dist = cardCenter - center;
            float ratio = Math.min(1f, Math.abs(dist) / Math.max(1f, half));

            float scale = 1f - 0.08f * ratio;
            float alpha = 1f - 0.35f * ratio;
            v.setScaleX(scale);
            v.setScaleY(scale);
            v.setAlpha(alpha);
            c.logo.setTranslationX(maxShift * ratio * (dist >= 0 ? 1f : -1f));
        }
    }

    private void snapToNearest() {
        if (cards.isEmpty() || carousel.getWidth() == 0) return;
        int center = carousel.getScrollX() + carousel.getWidth() / 2;
        int best = 0;
        int bestDist = Integer.MAX_VALUE;
        for (int i = 0; i < cards.size(); i++) {
            View v = cards.get(i).root;
            int c = v.getLeft() + v.getWidth() / 2;
            int d = Math.abs(c - center);
            if (d < bestDist) {
                bestDist = d;
                best = i;
            }
        }
        selectCard(best, true);
    }

    private void selectCard(int index, boolean scroll) {
        if (index < 0 || index >= cards.size()) return;
        if (index != selectedIndex) animateAccentTo(cards.get(index).accent);
        selectedIndex = index;
        updateTabs();
        updateAction();
        if (scroll) {
            View v = cards.get(index).root;
            int target = v.getLeft() - (carousel.getWidth() - v.getWidth()) / 2;
            int max = Math.max(0, cardsContainer.getWidth() - carousel.getWidth());
            if (target < 0) target = 0;
            if (target > max) target = max;
            carousel.smoothScrollTo(target, 0);
        }
    }

    // ------------------------------------------------------------- header

    private void setupHeader() {
        ImageButton settings = findViewById(R.id.btn_settings);
        addPressScale(settings);
        settings.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                startActivity(new Intent(MainActivity.this, SettingsActivity.class));
                overridePendingTransition(0, 0);
            }
        });
        rootPill.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                executor.execute(new Runnable() {
                    @Override
                    public void run() {
                        final boolean ok = RootShell.isRoot();
                        ui.post(new Runnable() {
                            @Override
                            public void run() {
                                status.put("root", ok ? "0" : "");
                                renderRootPill(ok);
                                updateAction();
                            }
                        });
                    }
                });
            }
        });
        renderRootPill("0".equals(status.get("root")));
    }

    private void renderRootPill(boolean ok) {
        rootPill.setText(ok ? R.string.root_ok : R.string.root_no);
        rootPill.setTextColor(getColorCompat(ok ? R.color.ok : R.color.warn));
        rootPill.setBackgroundResource(ok ? R.drawable.pill_root_ok : R.drawable.pill_root_no);

        // Точка — отдельный compound drawable, поэтому пульсирует только она,
        // а текст и фон пилюли остаются неподвижными.
        GradientDrawable dot = new GradientDrawable();
        dot.setShape(GradientDrawable.OVAL);
        dot.setColor(getColorCompat(ok ? R.color.ok : R.color.warn));
        int size = dp(8);
        dot.setSize(size, size);
        rootPill.setCompoundDrawablePadding(dp(6));
        rootPill.setCompoundDrawablesRelativeWithIntrinsicBounds(dot, null, null, null);

        if (rootPulse != null) rootPulse.cancel();
        if (ok) {
            rootPulse = ValueAnimator.ofInt(255, 89);
            rootPulse.setDuration(1400);
            rootPulse.setRepeatCount(ValueAnimator.INFINITE);
            rootPulse.setRepeatMode(ValueAnimator.REVERSE);
            rootPulse.addUpdateListener(new ValueAnimator.AnimatorUpdateListener() {
                @Override
                public void onAnimationUpdate(ValueAnimator a) {
                    dot.setAlpha((Integer) a.getAnimatedValue());
                }
            });
            rootPulse.start();
        } else {
            dot.setAlpha(255);
        }
    }

    private void setupTabs() {
        View.OnClickListener l = new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (v == tabLineage) selectCard(0, true);
                else if (v == tabGapps) selectCard(1, true);
                else selectCard(2, true);
            }
        };
        tabLineage.setOnClickListener(l);
        tabGapps.setOnClickListener(l);
        tabEvox.setOnClickListener(l);
    }

    private void updateTabs() {
        TextView[] tabs = {tabLineage, tabGapps, tabEvox};
        for (int i = 0; i < tabs.length; i++) {
            boolean on = i == selectedIndex;
            int accent = animatedAccent >= 0
                    ? animatedAccent
                    : Color.parseColor("#167C80");
            tabs[i].setBackground(on
                    ? roundRect(withAlpha(accent, 0x3A), 50, withAlpha(accent, 0x99), 1)
                    : getDrawableCompat(R.drawable.tab_unselected));
            tabs[i].setTextColor(on ? getColorCompat(R.color.text) : getColorCompat(R.color.text_muted));
        }
    }

    private void animateAccentTo(int target) {
        if (animatedAccent < 0) {
            animatedAccent = target;
            return;
        }
        if (accentAnimator != null) accentAnimator.cancel();
        if (animatedAccent == target) return;

        accentAnimator = ValueAnimator.ofObject(new ArgbEvaluator(), animatedAccent, target);
        accentAnimator.setDuration(260);
        accentAnimator.addUpdateListener(new ValueAnimator.AnimatorUpdateListener() {
            @Override
            public void onAnimationUpdate(ValueAnimator a) {
                animatedAccent = (Integer) a.getAnimatedValue();
                updateTabs();
                applyAccentToAction();
            }
        });
        accentAnimator.start();
    }

    private void applyAccentToAction() {
        Card c = selectedCard();
        if (c == null || Pipeline.running || !"0".equals(status.get("root"))) return;
        if (c.ok) {
            actionBtn.setBackground(roundRect(animatedAccent, 16, 0, 0));
        } else {
            actionBtn.setBackground(roundRect(withAlpha(animatedAccent, 0xE6), 16, 0, 0));
        }
    }

    // ------------------------------------------------------------- action

    private void setupAction() {
        addPressScale(actionBtn);
        actionBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Card c = selectedCard();
                if (c == null) {
                    toast("Нет данных о системах");
                    return;
                }
                if (Pipeline.running) {
                    if (c.sys.id.equals(Pipeline.systemId)) {
                        Pipeline.cancel();
                        toast("Отмена: докачка продолжится при следующем запуске");
                    } else {
                        toast("Уже готовится другая система");
                    }
                    return;
                }
                if (!"0".equals(status.get("root"))) {
                    toast("Нет root: действие недоступно");
                    return;
                }
                if (c.ok) confirmStart(c);
                else startPrepare(c);
            }
        });
    }

    private void updateAction() {
        Card c = selectedCard();
        if (c == null) {
            actionBtn.setEnabled(false);
            return;
        }
        boolean root = "0".equals(status.get("root"));
        if (Pipeline.running) {
            boolean mine = c.sys.id.equals(Pipeline.systemId);
            actionBtn.setEnabled(mine);
            if (mine) {
                actionBtn.setText(R.string.btn_cancel);
            } else {
                actionBtn.setText("Идёт подготовка другой системы");
            }
            actionBtn.setTextColor(Color.WHITE);
            actionBtn.setBackground(roundRect(Color.parseColor("#B91C1C"), 16, 0, 0));
            return;
        }
        actionBtn.setEnabled(root);
        actionBtn.setTextColor(Color.WHITE);
        int accent = animatedAccent >= 0 ? animatedAccent : c.accent;
        if (!root) {
            actionBtn.setText("Нужен root");
            actionBtn.setBackground(roundRect(Color.parseColor("#1A1D24"), 16,
                    Color.parseColor("#2A2F3A"), 1));
            actionBtn.setTextColor(getColorCompat(R.color.text_dim));
        } else if (c.ok) {
            actionBtn.setText(R.string.btn_start);
            actionBtn.setBackground(roundRect(accent, 16, 0, 0));
        } else {
            actionBtn.setText(R.string.btn_download);
            actionBtn.setBackground(roundRect(withAlpha(accent, 0xE6), 16, 0, 0));
        }
    }

    // ------------------------------------------------------------- status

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
            RootShell.Result id = RootShell.run("id -u", 12);
            m.put("root", id.code == 0 && "0".equals(id.out.trim()) ? "0" : "");
            m.put("host_ui", "1");
        }
        return m;
    }

    private void renderStatus() {
        boolean root = "0".equals(status.get("root"));
        renderRootPill(root);

        for (Card c : cards) {
            String key = c.sys.id.replace('-', '_');
            c.imageSize = num(status.get("img_" + key + "_size"));
            c.present = "1".equals(status.get("img_" + key + "_present")) || c.imageSize > 0;
            String marker = str(status.get("img_" + key + "_verified"));
            c.ok = c.sys.imageSize > 0
                    && c.imageSize == c.sys.imageSize
                    && c.sys.imageSha256.equalsIgnoreCase(marker);

            if (c.ok) {
                setBadge(c, getString(R.string.ready) + " • " + GsiDownloader.human(c.imageSize),
                        R.color.ok, 0x2610B981);
            } else if (c.present) {
                setBadge(c, "Не проверен", R.color.warn, 0x26F59E0B);
            } else {
                setBadge(c, getString(R.string.not_ready), R.color.text_dim, 0x1A000000);
            }
        }

        resetCardLogos();
        renderPipeline();
        updateAction();
    }

    private void setBadge(Card c, String text, int colorRes, int bgColor) {
        c.badge.setText(text);
        c.badge.setTextColor(getColorCompat(colorRes));
        c.badge.setBackground(roundRect(bgColor, 50, withAlpha(getColorCompat(colorRes), 0x55), 1));
    }

    // ------------------------------------------------------------ pipeline

    private void startPrepare(Card c) {
        if (Pipeline.running) {
            toast("Подготовка уже идёт");
            return;
        }
        finishedNotified = false;
        Pipeline.success = false;
        Pipeline.error = "";
        c.scroll.setVisibility(View.GONE);
        showTelemetry(c);
        c.progress.setIndeterminate(true);
        c.percent.setText("Подготовка…");
        c.speed.setText("");
        c.size.setText("");

        Intent i = new Intent(this, PipelineService.class);
        i.setAction(PipelineService.ACTION_PREPARE);
        i.putExtra(PipelineService.EXTRA_SYSTEM, c.sys.id);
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
        Card c = cardBySystem(Pipeline.systemId);
        if (c == null) c = selectedCard();

        if (running) {
            finishedNotified = false;
            if (c != null) {
                if (c.telemetry.getVisibility() != View.VISIBLE) showTelemetry(c);
                if (Pipeline.percent >= 0) {
                    c.progress.setIndeterminate(false);
                    c.progress.setProgress(Pipeline.percent);
                    c.percent.setText(Pipeline.percent + "%");
                } else {
                    c.progress.setIndeterminate(true);
                    c.percent.setText(Pipeline.step);
                }
                if (Pipeline.total > 0) {
                    c.size.setText(GsiDownloader.human(Pipeline.done)
                            + " / " + GsiDownloader.human(Pipeline.total));
                } else if (Pipeline.status != null && Pipeline.status.length() > 0) {
                    c.size.setText(Pipeline.status);
                }
                c.speed.setText(Pipeline.speed > 0
                        ? GsiDownloader.human(Pipeline.speed) + "/с" : "");
            }
            updateAction();
            return;
        }

        if (c != null) {
            if (c.telemetry != null) {
                c.progress.setIndeterminate(false);
                if (c.telemetryShown) hideTelemetry(c);
            }
        }

        if (!finishedNotified && (Pipeline.success
                || (Pipeline.error != null && Pipeline.error.length() > 0))) {
            finishedNotified = true;
            String text = Pipeline.success ? "Образ подготовлен" : "Ошибка: " + Pipeline.error;
            toast(text);
            if (c != null && Pipeline.success) {
                c.logText.setText("Готово. Образ проверен по SHA-256.\n");
            }
            refreshStatus();
        }
        updateAction();
    }

    private void confirmStart(final Card c) {
        int battery = (int) num(status.get("battery"));
        if (battery > 0 && battery < 10) {
            new AlertDialog.Builder(this)
                    .setTitle("Слишком низкий заряд")
                    .setMessage("Батарея: " + battery + "%.\n\nНужно минимум 10%, иначе "
                            + "watchdog вернёт host почти сразу.")
                    .setPositiveButton("Понятно", null)
                    .show();
            return;
        }
        long freeKb = num(status.get("free_kb"));
        StringBuilder msg = new StringBuilder();
        msg.append("✓ Root\n✓ Образ проверен по SHA-256\n");
        msg.append(battery > 0 ? "✓ Заряд " + battery + "%" : "• Заряд неизвестен");
        msg.append("\n• Свободно ")
                .append(freeKb > 0 ? GsiDownloader.human(freeKb * 1024L) : "?");
        msg.append("\n\nЗапускается ").append(c.sys.title()).append(".");
        msg.append("\nВыход: Vol+ и Vol− (2 сек).");

        new AlertDialog.Builder(this)
                .setTitle("Запустить " + c.sys.title() + "?")
                .setMessage(msg.toString())
                .setNegativeButton("Отмена", null)
                .setPositiveButton("Запустить", (d, w) -> launchSession(c))
                .show();
    }

    private void launchSession(final Card c) {
        toast("Запуск сессии…");
        c.telemetry.setVisibility(View.GONE);
        showTerminal(c);

        executor.execute(new Runnable() {
            @Override
            public void run() {
                try {
                    Pipeline.syncPayload(MainActivity.this);
                } catch (Exception e) {
                    appendLog(c, "Не удалось обновить скрипты: " + e.getMessage());
                    ui.post(() -> toast("Не удалось обновить скрипты"));
                    return;
                }
                appendLog(c, "Скрипты синхронизированы.\nВыбор системы: " + c.sys.id);
                RootShell.Result sel = RootShell.run(
                        "sh " + Pipeline.STAGE + "/apk_select_system.sh " + q(c.sys.id), 30);
                if (sel.code != 0 || !sel.all().contains("ACTIVE=")) {
                    appendLog(c, "Не удалось выбрать систему:\n" + sel.all());
                    ui.post(() -> toast("Не удалось выбрать систему"));
                    return;
                }
                appendLog(c, sel.out.trim());

                String cmd = "cd " + Pipeline.STAGE
                        + " && echo \"$(date) launch uid=$(id -u)\" >> data/launch.log"
                        + " && : > data/run.log"
                        + " && (AUTO_RETURN_SEC=0 setsid sh start_bg.sh"
                        + " </dev/null >/dev/null 2>&1 &)"
                        + " && sleep 1";
                RootShell.Result r = RootShell.run(cmd, 25);
                final String info = r.code == 0
                        ? "Сессия запускается. Экран скоро переключится."
                        : "Не удалось запустить: " + r.all();
                appendLog(c, info);
                ui.post(new Runnable() {
                    @Override
                    public void run() {
                        toast(info);
                        startLogPolling();
                    }
                });
            }
        });
    }

    private void startLogPolling() {
        if (logPolling) return;
        logPolling = true;
        ui.postDelayed(logPoller, 2000);
    }

    private void showTelemetry(Card c) {
        c.telemetryShown = true;
        c.telemetry.animate().cancel();
        c.telemetry.setVisibility(View.VISIBLE);
        c.telemetry.setAlpha(0f);
        c.telemetry.setTranslationY(dp(20));
        c.telemetry.animate().alpha(1f).translationY(0f)
                .setDuration(250)
                .setInterpolator(new DecelerateInterpolator())
                .start();

        c.logo.animate().cancel();
        c.logo.animate().translationY(-dp(28)).scaleX(0.85f).scaleY(0.85f)
                .setDuration(250)
                .setInterpolator(new DecelerateInterpolator())
                .start();
    }

    private void hideTelemetry(Card c) {
        c.telemetryShown = false;
        c.telemetry.animate().cancel();
        c.telemetry.animate().alpha(0f).translationY(dp(20))
                .setDuration(180)
                .withEndAction(new Runnable() {
                    @Override
                    public void run() {
                        c.telemetry.setVisibility(View.GONE);
                        c.telemetry.setAlpha(1f);
                        c.telemetry.setTranslationY(0f);
                    }
                })
                .start();
        resetLogo(c);
    }

    private void showTerminal(Card c) {
        c.telemetryShown = false;
        c.telemetry.animate().cancel();
        c.telemetry.setVisibility(View.GONE);
        c.telemetry.setAlpha(1f);
        c.telemetry.setTranslationY(0f);

        View parent = (View) c.logo.getParent();
        float targetY = -Math.max(0f,
                (parent.getHeight() - c.logo.getHeight()) / 2f - dp(8));
        c.logo.animate().cancel();
        c.logo.animate().translationY(targetY).scaleX(0.45f).scaleY(0.45f)
                .setDuration(320)
                .setInterpolator(new DecelerateInterpolator())
                .start();

        c.scroll.animate().cancel();
        c.scroll.setVisibility(View.VISIBLE);
        c.scroll.setAlpha(0f);
        c.scroll.setScaleY(0.9f);
        c.scroll.setPivotY(parent.getHeight());
        c.scroll.animate().alpha(1f).scaleY(1f)
                .setDuration(320)
                .setInterpolator(new DecelerateInterpolator())
                .start();
        c.logText.setText("Запуск контейнера…\n");
    }

    private void resetCardLogos() {
        if (Pipeline.running) return;
        for (Card c : cards) {
            resetLogo(c);
        }
    }

    private void resetLogo(Card c) {
        c.logo.animate().cancel();
        c.logo.setTranslationY(0f);
        c.logo.setTranslationX(0f);
        c.logo.setScaleX(1f);
        c.logo.setScaleY(1f);
        c.logo.setAlpha(1f);
    }

    private void appendLog(Card c, String line) {
        final String text = (c.logText.getText() + "\n" + line).trim();
        final String t = trim(text, 6000);
        ui.post(new Runnable() {
            @Override
            public void run() {
                c.logText.setText(t);
                c.scroll.post(new Runnable() {
                    @Override
                    public void run() {
                        c.scroll.smoothScrollTo(0, c.logText.getBottom());
                    }
                });
            }
        });
    }

    private static String q(String s) {
        return "'" + s.replace("'", "'\\''") + "'";
    }

    // ------------------------------------------------------------- utils

    /** Лёгкое сжатие при нажатии и пружинистый возврат при отпускании. */
    private void addPressScale(final View v) {
        v.setOnTouchListener(new View.OnTouchListener() {
            @Override
            public boolean onTouch(View view, MotionEvent event) {
                switch (event.getActionMasked()) {
                    case MotionEvent.ACTION_DOWN:
                        view.animate().scaleX(0.96f).scaleY(0.96f)
                                .setDuration(90)
                                .setInterpolator(new DecelerateInterpolator())
                                .start();
                        break;
                    case MotionEvent.ACTION_UP:
                    case MotionEvent.ACTION_CANCEL:
                        view.animate().scaleX(1f).scaleY(1f)
                                .setDuration(180)
                                .setInterpolator(new OvershootInterpolator(2f))
                                .start();
                        break;
                }
                return false;
            }
        });
    }

    private int dp(int v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }

    private int getColorCompat(int res) {
        return getResources().getColor(res, getTheme());
    }

    @SuppressWarnings("deprecation")
    private android.graphics.drawable.Drawable getDrawableCompat(int res) {
        return getResources().getDrawable(res, getTheme());
    }

    private GradientDrawable roundRect(int color, int radiusDp, int strokeColor, int strokeDp) {
        GradientDrawable g = new GradientDrawable();
        g.setShape(GradientDrawable.RECTANGLE);
        g.setColor(color);
        g.setCornerRadius(dp(radiusDp));
        if (strokeColor != 0) g.setStroke(dp(strokeDp), strokeColor);
        return g;
    }

    private static int withAlpha(int color, int alpha) {
        return Color.argb(alpha, Color.red(color), Color.green(color), Color.blue(color));
    }

    private static int parseColor(String value, int def) {
        try {
            return Color.parseColor(value);
        } catch (Exception e) {
            return def;
        }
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

    private static String trim(String s, int max) {
        if (s == null) return "";
        return s.length() <= max ? s : s.substring(s.length() - max);
    }

    private void toast(String s) {
        Toast.makeText(this, s, Toast.LENGTH_LONG).show();
    }
}
