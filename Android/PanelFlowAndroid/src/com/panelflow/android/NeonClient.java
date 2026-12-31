package com.panelflow.android;

import android.content.ContentResolver;
import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.net.Uri;
import android.util.Base64;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URI;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.List;
import java.util.Locale;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;

/**
 * Direct Neon Serverless PostgreSQL HTTPS client (/sql endpoint).
 * Shares the exact same schema as PanelFlow for macOS so comics, RF-DETR panel rects,
 * and reading progress sync seamlessly across Mac and Android.
 */
public final class NeonClient {

    private static final String PREFS = "panelflow_neon_prefs";
    private static final String KEY_CONN = "neon_connection_string";
    private static final String KEY_DISCONNECTED = "neon_explicitly_disconnected";

    // Pre-configured strict READ-ONLY Neon role (panelflow_reader, SELECT-only) so anyone can read uploaded comics.
    // Owner/admin credentials are never embedded in the APK — paste your owner URI in Neon settings on your own device to unlock uploads.
    public static final String DEFAULT_READ_ONLY_CONNECTION_STRING =
        "postgresql://panelflow_reader:pf_ro_YI1zTrn3n7xxRiTNnnyGuSH9Vjyf@ep-round-bonus-bs6g3q44-pooler.c-7.ap-southeast-1.aws.neon.tech/neondb?sslmode=require&channel_binding=require";

    public static final class CloudComic {
        public final String id;
        public final String title;
        public final String format;
        public final int pageCount;
        public final String coverB64;
        public int lastPageIndex;
        public int lastPanelIndex;
        public boolean isFavorite;
        public boolean isCompleted;

        public CloudComic(String id, String title, String format, int pageCount, String coverB64,
                          int lastPageIndex, int lastPanelIndex, boolean isFavorite, boolean isCompleted) {
            this.id = id;
            this.title = title;
            this.format = format;
            this.pageCount = pageCount;
            this.coverB64 = coverB64;
            this.lastPageIndex = lastPageIndex;
            this.lastPanelIndex = lastPanelIndex;
            this.isFavorite = isFavorite;
            this.isCompleted = isCompleted;
        }

        public int progressPercent() {
            if (isCompleted) return 100;
            if (pageCount <= 0) return 0;
            return Math.min(100, Math.max(0, Math.round((lastPageIndex + 1) * 100f / pageCount)));
        }
    }

    public static final class PanelRect {
        public final float x, y, width, height;
        public PanelRect(float x, float y, float width, float height) {
            this.x = x; this.y = y; this.width = width; this.height = height;
        }
    }

    public static final class PageMeta {
        public final int pageIndex;
        public final int width;
        public final int height;
        public final List<PanelRect> panels;

        public PageMeta(int pageIndex, int width, int height, List<PanelRect> panels) {
            this.pageIndex = pageIndex;
            this.width = width;
            this.height = height;
            this.panels = panels;
        }
    }

    public static final class SyncStatus {
        public final String host;
        public final int comicCount;
        public final long storageBytes;
        public final boolean canWrite;

        public SyncStatus(String host, int comicCount, long storageBytes, boolean canWrite) {
            this.host = host;
            this.comicCount = comicCount;
            this.storageBytes = storageBytes;
            this.canWrite = canWrite;
        }
    }

    public interface ProgressListener {
        void onProgress(int percent, String message);
    }

    private final SharedPreferences prefs;

    public NeonClient(Context ctx) {
        this.prefs = ctx.getApplicationContext().getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }

    public String getConnectionString() {
        if (prefs.getBoolean(KEY_DISCONNECTED, false)) {
            return "";
        }
        String saved = prefs.getString(KEY_CONN, "");
        return (saved != null && !saved.isEmpty()) ? saved : DEFAULT_READ_ONLY_CONNECTION_STRING;
    }

    public boolean isUsingCustomConnection() {
        if (prefs.getBoolean(KEY_DISCONNECTED, false)) return false;
        String saved = prefs.getString(KEY_CONN, "");
        return saved != null && !saved.isEmpty() && !saved.equals(DEFAULT_READ_ONLY_CONNECTION_STRING);
    }

    public void resetToReadOnlyDefault() {
        prefs.edit().putBoolean(KEY_DISCONNECTED, false).remove(KEY_CONN).apply();
    }

    public void setConnectionString(String conn) {
        String trimmed = conn == null ? "" : conn.trim();
        if (trimmed.isEmpty()) {
            prefs.edit().putBoolean(KEY_DISCONNECTED, true).remove(KEY_CONN).apply();
        } else {
            prefs.edit().putBoolean(KEY_DISCONNECTED, false).putString(KEY_CONN, trimmed).apply();
        }
    }

    public boolean isConfigured() {
        return parseSqlUrl(getConnectionString()) != null;
    }

    public static String normalizeConnectionString(String raw) {
        if (raw == null) return "";
        String t = raw.trim();
        if (t.startsWith("postgres://")) {
            return "postgresql://" + t.substring("postgres://".length());
        }
        return t;
    }

    public static String parseSqlUrl(String raw) {
        try {
            String norm = normalizeConnectionString(raw);
            if (!norm.startsWith("postgresql://")) return null;
            URI uri = URI.create(norm);
            String host = uri.getHost();
            if (host == null || host.isEmpty()) return null;
            return "https://" + host + "/sql";
        } catch (Exception e) {
            return null;
        }
    }

    public static String parseHost(String raw) {
        try {
            URI uri = URI.create(normalizeConnectionString(raw));
            return uri.getHost() != null ? uri.getHost() : "";
        } catch (Exception e) {
            return "";
        }
    }

    public List<List<String>> executeSql(String query, Object[] params, String connOverride) throws Exception {
        String raw = connOverride != null ? connOverride : getConnectionString();
        String norm = normalizeConnectionString(raw);
        String sqlUrl = parseSqlUrl(norm);
        if (sqlUrl == null) {
            throw new IllegalStateException("Invalid Neon PostgreSQL connection string.");
        }

        JSONObject body = new JSONObject();
        body.put("query", query);
        JSONArray arr = new JSONArray();
        if (params != null) {
            for (Object p : params) {
                arr.put(p == null ? JSONObject.NULL : p);
            }
        }
        body.put("params", arr);

        HttpURLConnection conn = (HttpURLConnection) new URL(sqlUrl).openConnection();
        conn.setRequestMethod("POST");
        conn.setConnectTimeout(15000);
        conn.setReadTimeout(35000);
        conn.setDoOutput(true);
        conn.setRequestProperty("Content-Type", "application/json");
        conn.setRequestProperty("Neon-Connection-String", norm);
        conn.setRequestProperty("Neon-Array-Mode", "true");
        conn.setRequestProperty("Neon-Raw-Text-Output", "true");

        byte[] payload = body.toString().getBytes(StandardCharsets.UTF_8);
        try (OutputStream os = conn.getOutputStream()) {
            os.write(payload);
        }

        int code = conn.getResponseCode();
        InputStream stream = (code >= 200 && code < 300) ? conn.getInputStream() : conn.getErrorStream();
        StringBuilder sb = new StringBuilder();
        if (stream != null) {
            try (BufferedReader br = new BufferedReader(new InputStreamReader(stream, StandardCharsets.UTF_8))) {
                String line;
                while ((line = br.readLine()) != null) sb.append(line);
            }
        }
        conn.disconnect();

        if (code < 200 || code >= 300) {
            throw new RuntimeException("Neon HTTP " + code + ": " + sb);
        }

        JSONObject resp = new JSONObject(sb.toString());
        JSONArray rowsArr = resp.optJSONArray("rows");
        List<List<String>> rows = new ArrayList<>();
        if (rowsArr != null) {
            for (int i = 0; i < rowsArr.length(); i++) {
                JSONArray r = rowsArr.optJSONArray(i);
                List<String> row = new ArrayList<>();
                if (r != null) {
                    for (int j = 0; j < r.length(); j++) {
                        row.add(r.isNull(j) ? null : r.optString(j, null));
                    }
                }
                rows.add(row);
            }
        }
        return rows;
    }

    public SyncStatus connectAndInit(String connStr) throws Exception {
        String norm = normalizeConnectionString(connStr);
        List<List<String>> privRows = executeSql(
            "SELECT to_regclass('public.panelflow_comics') IS NOT NULL, " +
            "CASE WHEN to_regclass('public.panelflow_comics') IS NOT NULL " +
            "THEN has_table_privilege(current_user, 'panelflow_comics', 'INSERT') ELSE TRUE END",
            null, norm
        );
        boolean tablesExist = !privRows.isEmpty() && privRows.get(0).size() >= 2
            && privRows.get(0).get(0) != null && privRows.get(0).get(0).toLowerCase(Locale.US).startsWith("t");
        boolean canWrite = !privRows.isEmpty() && privRows.get(0).size() >= 2
            && privRows.get(0).get(1) != null && privRows.get(0).get(1).toLowerCase(Locale.US).startsWith("t");

        if (!tablesExist || canWrite) {
            executeSql(
                "CREATE TABLE IF NOT EXISTS panelflow_comics (" +
                "id TEXT PRIMARY KEY, " +
                "title TEXT NOT NULL, " +
                "format TEXT NOT NULL DEFAULT 'CBZ', " +
                "page_count INTEGER NOT NULL DEFAULT 0, " +
                "cover_b64 TEXT, " +
                "last_page_index INTEGER NOT NULL DEFAULT 0, " +
                "last_panel_index INTEGER NOT NULL DEFAULT 0, " +
                "is_favorite BOOLEAN NOT NULL DEFAULT FALSE, " +
                "is_completed BOOLEAN NOT NULL DEFAULT FALSE, " +
                "updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW())",
                null, norm
            );
            executeSql(
                "CREATE TABLE IF NOT EXISTS panelflow_pages (" +
                "comic_id TEXT NOT NULL REFERENCES panelflow_comics(id) ON DELETE CASCADE, " +
                "page_index INTEGER NOT NULL, " +
                "width INTEGER NOT NULL, " +
                "height INTEGER NOT NULL, " +
                "image_b64 TEXT NOT NULL, " +
                "panels_json TEXT NOT NULL DEFAULT '[]', " +
                "PRIMARY KEY (comic_id, page_index))",
                null, norm
            );
        }
        setConnectionString(norm);
        return fetchStatus();
    }

    public SyncStatus fetchStatus() throws Exception {
        List<List<String>> rows = executeSql(
            "SELECT (SELECT COUNT(*) FROM panelflow_comics), pg_database_size(current_database()), " +
            "has_table_privilege(current_user, 'panelflow_comics', 'INSERT')",
            null, null
        );
        int count = 0;
        long bytes = 0;
        boolean canWrite = false;
        if (!rows.isEmpty() && rows.get(0).size() >= 3) {
            count = parseInt(rows.get(0).get(0), 0);
            bytes = parseLong(rows.get(0).get(1), 0);
            canWrite = rows.get(0).get(2) != null && rows.get(0).get(2).toLowerCase(Locale.US).startsWith("t");
        }
        return new SyncStatus(parseHost(getConnectionString()), count, bytes, canWrite);
    }

    public List<CloudComic> listComics() throws Exception {
        List<List<String>> rows = executeSql(
            "SELECT id, title, format, page_count, cover_b64, last_page_index, last_panel_index, is_favorite, is_completed " +
            "FROM panelflow_comics ORDER BY updated_at DESC",
            null, null
        );
        List<CloudComic> out = new ArrayList<>();
        for (List<String> r : rows) {
            if (r.size() < 9 || r.get(0) == null || r.get(1) == null) continue;
            out.add(new CloudComic(
                r.get(0),
                r.get(1),
                r.get(2) != null ? r.get(2) : "CBZ",
                parseInt(r.get(3), 0),
                r.get(4),
                parseInt(r.get(5), 0),
                parseInt(r.get(6), 0),
                r.get(7) != null && r.get(7).toLowerCase(Locale.US).startsWith("t"),
                r.get(8) != null && r.get(8).toLowerCase(Locale.US).startsWith("t")
            ));
        }
        return out;
    }

    public List<PageMeta> fetchPagesMeta(String comicId) throws Exception {
        List<List<String>> rows = executeSql(
            "SELECT page_index, width, height, panels_json FROM panelflow_pages WHERE comic_id = $1 ORDER BY page_index ASC",
            new Object[]{comicId}, null
        );
        List<PageMeta> out = new ArrayList<>();
        for (List<String> r : rows) {
            if (r.size() < 4) continue;
            int idx = parseInt(r.get(0), out.size());
            int w = parseInt(r.get(1), 1000);
            int h = parseInt(r.get(2), 1500);
            List<PanelRect> panels = parsePanels(r.get(3));
            out.add(new PageMeta(idx, w, h, panels));
        }
        return out;
    }

    public File fetchOrCachePageFile(String comicId, int pageIndex, File cacheRoot) throws Exception {
        File comicDir = new File(new File(cacheRoot, "cloud"), comicId);
        if (!comicDir.exists()) comicDir.mkdirs();
        File target = new File(comicDir, String.format(Locale.US, "page_%04d.jpg", pageIndex));
        if (target.exists() && target.length() > 256) {
            return target;
        }
        List<List<String>> rows = executeSql(
            "SELECT image_b64 FROM panelflow_pages WHERE comic_id = $1 AND page_index = $2",
            new Object[]{comicId, pageIndex}, null
        );
        if (rows.isEmpty() || rows.get(0).isEmpty() || rows.get(0).get(0) == null) {
            throw new RuntimeException("Page " + (pageIndex + 1) + " not found in Neon.");
        }
        byte[] bytes = Base64.decode(rows.get(0).get(0), Base64.DEFAULT);
        try (FileOutputStream fos = new FileOutputStream(target)) {
            fos.write(bytes);
        }
        return target;
    }

    public void syncProgress(String comicId, int pageIndex, int panelIndex, int totalPages) {
        if (!isConfigured() || comicId == null || comicId.isEmpty()) return;
        try {
            boolean completed = totalPages > 1 && pageIndex >= totalPages - 1;
            executeSql(
                "UPDATE panelflow_comics SET last_page_index = $2, last_panel_index = $3, " +
                "is_completed = CASE WHEN $4 THEN TRUE ELSE is_completed END, updated_at = NOW() WHERE id = $1",
                new Object[]{comicId, pageIndex, panelIndex, completed}, null
            );
        } catch (Exception ignored) {
        }
    }

    public void deleteComic(String comicId) throws Exception {
        executeSql("DELETE FROM panelflow_comics WHERE id = $1", new Object[]{comicId}, null);
    }

    /**
     * Extracts a local .cbz/.zip comic selected on Android, compresses pages to crisp 1440px JPEGs,
     * and uploads directly to Neon PostgreSQL so it syncs back to your Mac too.
     */
    public CloudComic uploadLocalCbz(ContentResolver resolver, Uri uri, String displayName, ProgressListener listener) throws Exception {
        List<NamedBytes> rawPages = extractZipImages(resolver, uri);
        if (rawPages.isEmpty()) {
            throw new RuntimeException("No comic images found inside this .cbz archive.");
        }

        String title = cleanTitle(displayName);
        String comicId = stableComicId(title, rawPages.size());
        if (listener != null) listener.onProgress(5, "Creating cover for " + title + "...");

        EncodedImage cover = encodeJpeg(rawPages.get(0).data, 360, 72);
        executeSql(
            "INSERT INTO panelflow_comics (id, title, format, page_count, cover_b64, last_page_index, last_panel_index, is_favorite, is_completed, updated_at) " +
            "VALUES ($1, $2, 'CBZ', $3, $4, 0, 0, FALSE, FALSE, NOW()) " +
            "ON CONFLICT (id) DO UPDATE SET title = EXCLUDED.title, page_count = EXCLUDED.page_count, cover_b64 = EXCLUDED.cover_b64, updated_at = NOW()",
            new Object[]{comicId, title, rawPages.size(), cover != null ? cover.b64 : ""}, null
        );

        for (int i = 0; i < rawPages.size(); i++) {
            int pct = 8 + (int) (90f * i / Math.max(1, rawPages.size()));
            if (listener != null) listener.onProgress(pct, "Uploading page " + (i + 1) + " / " + rawPages.size() + "...");
            EncodedImage enc = encodeJpeg(rawPages.get(i).data, 1440, 78);
            if (enc == null) continue;
            executeSql(
                "INSERT INTO panelflow_pages (comic_id, page_index, width, height, image_b64, panels_json) " +
                "VALUES ($1, $2, $3, $4, $5, '[]') " +
                "ON CONFLICT (comic_id, page_index) DO UPDATE SET width = EXCLUDED.width, height = EXCLUDED.height, image_b64 = EXCLUDED.image_b64",
                new Object[]{comicId, i, enc.width, enc.height, enc.b64}, null
            );
        }

        if (listener != null) listener.onProgress(100, "Uploaded " + title + "!");
        return new CloudComic(comicId, title, "CBZ", rawPages.size(), cover != null ? cover.b64 : "", 0, 0, false, false);
    }

    private static final class NamedBytes {
        final String name;
        final byte[] data;
        NamedBytes(String name, byte[] data) { this.name = name; this.data = data; }
    }

    private static final class EncodedImage {
        final String b64;
        final int width;
        final int height;
        EncodedImage(String b64, int w, int h) { this.b64 = b64; this.width = w; this.height = h; }
    }

    private static List<NamedBytes> extractZipImages(ContentResolver resolver, Uri uri) throws Exception {
        List<NamedBytes> list = new ArrayList<>();
        try (InputStream is = resolver.openInputStream(uri);
             ZipInputStream zis = new ZipInputStream(is)) {
            ZipEntry entry;
            byte[] buf = new byte[16384];
            while ((entry = zis.getNextEntry()) != null) {
                if (entry.isDirectory()) continue;
                String name = entry.getName();
                String lower = name.toLowerCase(Locale.US);
                if (lower.contains("__macosx/") || lower.startsWith(".")) continue;
                if (lower.endsWith(".jpg") || lower.endsWith(".jpeg") || lower.endsWith(".png") || lower.endsWith(".webp")) {
                    ByteArrayOutputStream baos = new ByteArrayOutputStream();
                    int n;
                    while ((n = zis.read(buf)) > 0) baos.write(buf, 0, n);
                    list.add(new NamedBytes(name, baos.toByteArray()));
                }
            }
        }
        Collections.sort(list, Comparator.comparing(a -> a.name, String::compareToIgnoreCase));
        return list;
    }

    private static EncodedImage encodeJpeg(byte[] raw, int maxSide, int quality) {
        BitmapFactory.Options bounds = new BitmapFactory.Options();
        bounds.inJustDecodeBounds = true;
        BitmapFactory.decodeByteArray(raw, 0, raw.length, bounds);
        int sample = 1;
        while (Math.max(bounds.outWidth / sample, bounds.outHeight / sample) > maxSide * 2) {
            sample *= 2;
        }
        BitmapFactory.Options opts = new BitmapFactory.Options();
        opts.inSampleSize = sample;
        Bitmap bmp = BitmapFactory.decodeByteArray(raw, 0, raw.length, opts);
        if (bmp == null) return null;

        int w = bmp.getWidth();
        int h = bmp.getHeight();
        if (Math.max(w, h) > maxSide) {
            float scale = (float) maxSide / Math.max(w, h);
            int nw = Math.max(1, Math.round(w * scale));
            int nh = Math.max(1, Math.round(h * scale));
            Bitmap scaled = Bitmap.createScaledBitmap(bmp, nw, nh, true);
            bmp.recycle();
            bmp = scaled;
            w = nw;
            h = nh;
        }
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        bmp.compress(Bitmap.CompressFormat.JPEG, quality, out);
        bmp.recycle();
        return new EncodedImage(Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP), w, h);
    }

    private static List<PanelRect> parsePanels(String json) {
        List<PanelRect> out = new ArrayList<>();
        if (json == null || json.isEmpty()) return out;
        try {
            JSONArray arr = new JSONArray(json);
            for (int i = 0; i < arr.length(); i++) {
                JSONObject o = arr.optJSONObject(i);
                if (o == null) continue;
                out.add(new PanelRect(
                    (float) o.optDouble("x", 0),
                    (float) o.optDouble("y", 0),
                    (float) o.optDouble("width", 1),
                    (float) o.optDouble("height", 1)
                ));
            }
        } catch (Exception ignored) {
        }
        return out;
    }

    public static String cleanTitle(String raw) {
        if (raw == null || raw.isEmpty()) return "Comic";
        String s = raw.replaceAll("\\.(cbz|cbr|zip|rar)$", "").replace("_", " ").trim();
        return s.isEmpty() ? raw : s;
    }

    private static String stableComicId(String title, int pageCount) throws Exception {
        MessageDigest md = MessageDigest.getInstance("SHA-256");
        byte[] hash = md.digest((title.toLowerCase(Locale.US) + "|" + pageCount).getBytes(StandardCharsets.UTF_8));
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < 12; i++) sb.append(String.format(Locale.US, "%02x", hash[i]));
        return sb.toString();
    }

    private static int parseInt(String s, int fallback) {
        try { return s != null ? Integer.parseInt(s.trim()) : fallback; } catch (Exception e) { return fallback; }
    }

    private static long parseLong(String s, long fallback) {
        try { return s != null ? Long.parseLong(s.trim()) : fallback; } catch (Exception e) { return fallback; }
    }
}
