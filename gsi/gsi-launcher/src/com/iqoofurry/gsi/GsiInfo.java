package com.iqoofurry.gsi;

import android.content.Context;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.List;

/** Пины GSI/систем из assets/gsi.json. */
public final class GsiInfo {

    public static final String STAGE = "/data/local/tmp/z9_stage";

    public String version = "";
    public final List<SystemInfo> systems = new ArrayList<>();

    public static final class SystemInfo {
        public String id = "";
        public String name = "";
        public String variant = "";
        public String badge = "";
        public String chip1 = "";
        public String chip2 = "";
        public String accent = "#2563EB";
        public boolean experimental = false;
        public String url = "";
        public String archiveSha256 = "";
        public long archiveSize = 0;
        public String imageName = "";
        public String imageSha256 = "";
        public long imageSize = 0;

        public String title() {
            return variant == null || variant.length() == 0 ? name : name + " " + variant;
        }
    }

    public static GsiInfo load(Context context) throws Exception {
        String json = readAsset(context, "gsi.json");
        JSONObject o = new JSONObject(json);
        GsiInfo i = new GsiInfo();
        i.version = o.optString("version");
        JSONArray arr = o.optJSONArray("systems");
        if (arr != null) {
            for (int k = 0; k < arr.length(); k++) {
                JSONObject s = arr.getJSONObject(k);
                SystemInfo si = new SystemInfo();
                si.id = s.optString("id");
                si.name = s.optString("name");
                si.variant = s.optString("variant");
                si.badge = s.optString("badge");
                si.chip1 = s.optString("chip1");
                si.chip2 = s.optString("chip2");
                si.accent = s.optString("accent", "#2563EB");
                si.experimental = s.optBoolean("experimental", false);
                si.url = s.optString("url");
                si.archiveSha256 = s.optString("archive_sha256");
                si.archiveSize = s.optLong("archive_size");
                si.imageName = s.optString("image_name");
                si.imageSha256 = s.optString("image_sha256");
                si.imageSize = s.optLong("image_size");
                if (si.id.length() > 0) i.systems.add(si);
            }
        }
        return i;
    }

    public SystemInfo find(String id) {
        for (SystemInfo s : systems) {
            if (s.id.equals(id)) return s;
        }
        return null;
    }

    public static String readAsset(Context context, String path) throws Exception {
        try (InputStream in = context.getAssets().open(path)) {
            ByteArrayOutputStream b = new ByteArrayOutputStream();
            byte[] buf = new byte[65536];
            int n;
            while ((n = in.read(buf)) > 0) b.write(buf, 0, n);
            return b.toString("UTF-8");
        }
    }
}
