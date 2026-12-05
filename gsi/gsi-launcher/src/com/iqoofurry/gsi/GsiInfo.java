package com.iqoofurry.gsi;

import android.content.Context;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;

/** Пины GSI/payload из assets/gsi.json. */
public final class GsiInfo {

    public static final String STAGE = "/data/local/tmp/z9_stage";

    public String version = "";
    public String url = "";
    public String archiveSha256 = "";
    public long archiveSize = 0;
    public String imageName = "";
    public String imageSha256 = "";
    public long imageSize = 0;

    public static GsiInfo load(Context context) throws Exception {
        String json = readAsset(context, "gsi.json");
        JSONObject o = new JSONObject(json);
        GsiInfo i = new GsiInfo();
        i.version = o.optString("version");
        i.url = o.optString("url");
        i.archiveSha256 = o.optString("archive_sha256");
        i.archiveSize = o.optLong("archive_size");
        i.imageName = o.optString("image_name");
        i.imageSha256 = o.optString("image_sha256");
        i.imageSize = o.optLong("image_size");
        return i;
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
