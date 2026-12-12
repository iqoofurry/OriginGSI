package com.iqoofurry.gsi;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.os.Build;
import android.os.IBinder;

/** Foreground-сервис: подготовка GSI переживает уход приложения с экрана. */
public class PipelineService extends Service {

    public static final String ACTION_PREPARE = "com.iqoofurry.gsi.PREPARE";
    public static final String EXTRA_SYSTEM = "system";
    private static final String CHANNEL = "prepare";
    private static final int NOTIF_ID = 41;

    private final Pipeline.Listener listener = new Pipeline.Listener() {
        @Override
        public void onPipelineChanged() {
            updateNotification();
        }
    };

    @Override
    public void onCreate() {
        super.onCreate();
        createChannel(this);
        Pipeline.addListener(listener);
    }

    @Override
    public void onDestroy() {
        Pipeline.removeListener(listener);
        super.onDestroy();
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        String action = intent != null ? intent.getAction() : null;
        final String systemId = intent != null ? intent.getStringExtra(EXTRA_SYSTEM) : null;
        if (ACTION_PREPARE.equals(action)) {
            startForeground(NOTIF_ID, buildNotification(this, "Подготовка GSI…", 0));
            new Thread(new Runnable() {
                @Override
                public void run() {
                    try {
                        Pipeline.runPrepare(PipelineService.this, systemId);
                    } finally {
                        updateNotification();
                        stopForeground(true);
                        stopSelf();
                    }
                }
            }, "gsi-prepare").start();
        } else {
            stopSelf();
        }
        return START_NOT_STICKY;
    }

    private void updateNotification() {
        NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        if (nm == null) return;
        String text = Pipeline.step;
        if (Pipeline.status != null && Pipeline.status.length() > 0) text = text + " • " + Pipeline.status;
        int p = Pipeline.percent;
        nm.notify(NOTIF_ID, buildNotification(this, text, p));
    }

    private static Notification buildNotification(Context c, String text, int percent) {
        Intent i = new Intent(c, MainActivity.class);
        int flags = PendingIntent.FLAG_UPDATE_CURRENT;
        if (Build.VERSION.SDK_INT >= 23) flags |= PendingIntent.FLAG_IMMUTABLE;
        PendingIntent pi = PendingIntent.getActivity(c, 0, i, flags);

        Notification.Builder b;
        if (Build.VERSION.SDK_INT >= 26) {
            b = new Notification.Builder(c, CHANNEL);
        } else {
            b = new Notification.Builder(c);
        }
        b.setContentTitle(c.getString(R.string.notif_title))
                .setContentText(text)
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentIntent(pi)
                .setOngoing(Pipeline.running)
                .setOnlyAlertOnce(true);
        if (percent >= 0) b.setProgress(100, percent, false);
        else b.setProgress(0, 0, true);

        if (Build.VERSION.SDK_INT >= 31 && Pipeline.running) {
            // setForegroundServiceBehavior доступен с API 31; не критично.
        }
        return b.build();
    }

    private static void createChannel(Context c) {
        if (Build.VERSION.SDK_INT < 26) return;
        NotificationManager nm = (NotificationManager) c.getSystemService(NOTIFICATION_SERVICE);
        if (nm == null) return;
        NotificationChannel ch = new NotificationChannel(CHANNEL,
                c.getString(R.string.channel_name), NotificationManager.IMPORTANCE_LOW);
        ch.setShowBadge(false);
        nm.createNotificationChannel(ch);
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}
