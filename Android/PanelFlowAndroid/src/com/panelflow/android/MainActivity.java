package com.panelflow.android;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.database.Cursor;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.OpenableColumns;
import android.text.InputType;
import android.util.Base64;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.BaseAdapter;
import android.widget.Button;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.GridView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;
import android.widget.Toast;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * PanelFlow Android Cloud Library synced directly with your free Neon PostgreSQL database.
 * Upload comics on Mac or Android and read them anywhere with internet.
 */
public final class MainActivity extends Activity {

    private static final int REQ_PICK_CBZ = 1001;

    private NeonClient neon;
    private final ExecutorService io = Executors.newSingleThreadExecutor();
    private final Handler mainHandler = new Handler(Looper.getMainLooper());

    private final List<NeonClient.CloudComic> comics = new ArrayList<>();
    private final Map<String, Bitmap> coverCache = new HashMap<>();

    private TextView statusSubtitle;
    private Button uploadBtn;
    private boolean canWrite = false;
    private LinearLayout setupCard;
    private EditText connInput;
    private LinearLayout progressBanner;
    private ProgressBar progressBar;
    private TextView progressLabel;
    private GridView gridView;
    private ComicGridAdapter adapter;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        neon = new NeonClient(this);
        buildUI();
        if (neon.isConfigured()) {
            refreshLibrary();
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (neon.isConfigured()) {
            refreshLibrary();
        }
    }

    @Override
    protected void onDestroy() {
        super.onDestroy();
        io.shutdownNow();
    }

    private void buildUI() {
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(Color.rgb(12, 13, 17));

        // Top Bar
        LinearLayout topBar = new LinearLayout(this);
        topBar.setOrientation(LinearLayout.HORIZONTAL);
        topBar.setGravity(Gravity.CENTER_VERTICAL);
        topBar.setBackgroundColor(Color.rgb(19, 20, 26));
        topBar.setPadding(dp(16), dp(36), dp(14), dp(14));

        LinearLayout titleCol = new LinearLayout(this);
        titleCol.setOrientation(LinearLayout.VERTICAL);
        TextView appTitle = new TextView(this);
        appTitle.setText("PanelFlow Cloud");
        appTitle.setTextColor(Color.WHITE);
        appTitle.setTextSize(19);
        appTitle.setTypeface(Typeface.DEFAULT_BOLD);
        titleCol.addView(appTitle);

        statusSubtitle = new TextView(this);
        statusSubtitle.setText(neon.isConfigured() ? "Connected to Neon" : "Connect free Neon database");
        statusSubtitle.setTextColor(Color.rgb(156, 162, 178));
        statusSubtitle.setTextSize(12);
        titleCol.addView(statusSubtitle);
        topBar.addView(titleCol, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f));

        uploadBtn = pillButton("+ CBZ", Color.rgb(255, 138, 43), Color.BLACK);
        uploadBtn.setOnClickListener(v -> pickCbzToUpload());
        uploadBtn.setVisibility(View.GONE);
        topBar.addView(uploadBtn);

        Button settingsBtn = pillButton("Neon", Color.argb(28, 255, 255, 255), Color.WHITE);
        LinearLayout.LayoutParams setLp = new LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        setLp.setMargins(dp(8), 0, 0, 0);
        settingsBtn.setOnClickListener(v -> showNeonSettingsDialog());
        topBar.addView(settingsBtn, setLp);

        root.addView(topBar);

        // Progress Banner
        progressBanner = new LinearLayout(this);
        progressBanner.setOrientation(LinearLayout.HORIZONTAL);
        progressBanner.setGravity(Gravity.CENTER_VERTICAL);
        progressBanner.setBackgroundColor(Color.rgb(28, 30, 38));
        progressBanner.setPadding(dp(16), dp(10), dp(16), dp(10));
        progressBanner.setVisibility(View.GONE);

        progressBar = new ProgressBar(this, null, android.R.attr.progressBarStyleSmall);
        progressBanner.addView(progressBar);

        progressLabel = new TextView(this);
        progressLabel.setTextColor(Color.WHITE);
        progressLabel.setTextSize(12.5f);
        progressLabel.setPadding(dp(10), 0, 0, 0);
        progressBanner.addView(progressLabel);
        root.addView(progressBanner);

        // First-time Neon Setup Card
        setupCard = new LinearLayout(this);
        setupCard.setOrientation(LinearLayout.VERTICAL);
        setupCard.setPadding(dp(20), dp(22), dp(20), dp(22));
        GradientDrawable cardBg = new GradientDrawable();
        cardBg.setColor(Color.rgb(22, 24, 32));
        cardBg.setCornerRadius(dp(14));
        cardBg.setStroke(dp(1), Color.argb(30, 255, 255, 255));
        setupCard.setBackground(cardBg);

        TextView setupTitle = new TextView(this);
        setupTitle.setText("Connect Your Free Neon Database");
        setupTitle.setTextColor(Color.WHITE);
        setupTitle.setTextSize(17);
        setupTitle.setTypeface(Typeface.DEFAULT_BOLD);
        setupCard.addView(setupTitle);

        TextView setupDesc = new TextView(this);
        setupDesc.setText("Paste the exact same Neon PostgreSQL connection string used in PanelFlow for Mac to sync comics, panels, and reading progress anywhere.");
        setupDesc.setTextColor(Color.rgb(168, 174, 190));
        setupDesc.setTextSize(13);
        setupDesc.setPadding(0, dp(8), 0, dp(14));
        setupCard.addView(setupDesc);

        connInput = new EditText(this);
        connInput.setHint("postgresql://user:pass@ep-xxx.neon.tech/neondb?sslmode=require");
        connInput.setHintTextColor(Color.rgb(105, 110, 126));
        connInput.setTextColor(Color.WHITE);
        connInput.setTextSize(12.5f);
        connInput.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD);
        connInput.setPadding(dp(12), dp(10), dp(12), dp(10));
        GradientDrawable inputBg = new GradientDrawable();
        inputBg.setColor(Color.rgb(14, 15, 21));
        inputBg.setCornerRadius(dp(10));
        inputBg.setStroke(dp(1), Color.argb(40, 255, 255, 255));
        connInput.setBackground(inputBg);
        setupCard.addView(connInput);

        LinearLayout btnRow = new LinearLayout(this);
        btnRow.setOrientation(LinearLayout.HORIZONTAL);
        btnRow.setPadding(0, dp(14), 0, 0);

        Button connectBtn = pillButton("Connect & Sync", Color.rgb(255, 138, 43), Color.BLACK);
        connectBtn.setOnClickListener(v -> connectNeon(connInput.getText().toString()));
        btnRow.addView(connectBtn);

        Button neonSiteBtn = pillButton("Get Free Neon DB", Color.argb(28, 255, 255, 255), Color.WHITE);
        LinearLayout.LayoutParams siteLp = new LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        siteLp.setMargins(dp(10), 0, 0, 0);
        neonSiteBtn.setOnClickListener(v -> startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse("https://console.neon.tech"))));
        btnRow.addView(neonSiteBtn, siteLp);
        setupCard.addView(btnRow);

        LinearLayout.LayoutParams cardLp = new LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        cardLp.setMargins(dp(16), dp(24), dp(16), dp(16));
        root.addView(setupCard, cardLp);

        // Cloud Comic Cover Grid
        gridView = new GridView(this);
        gridView.setNumColumns(2);
        gridView.setHorizontalSpacing(dp(14));
        gridView.setVerticalSpacing(dp(16));
        gridView.setPadding(dp(16), dp(14), dp(16), dp(20));
        gridView.setClipToPadding(false);
        adapter = new ComicGridAdapter();
        gridView.setAdapter(adapter);
        gridView.setOnItemClickListener((parent, view, position, id) -> openComic(comics.get(position)));
        gridView.setOnItemLongClickListener((parent, view, position, id) -> {
            if (canWrite) {
                confirmDelete(comics.get(position));
                return true;
            }
            return false;
        });

        root.addView(gridView, new LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f));

        updateVisibility();
        setContentView(root);
    }

    private void updateVisibility() {
        boolean configured = neon.isConfigured();
        setupCard.setVisibility(configured ? View.GONE : View.VISIBLE);
        gridView.setVisibility(configured ? View.VISIBLE : View.GONE);
        if (uploadBtn != null) {
            uploadBtn.setVisibility(configured && canWrite ? View.VISIBLE : View.GONE);
        }
    }

    private void setBusy(boolean busy, String msg) {
        progressBanner.setVisibility(busy ? View.VISIBLE : View.GONE);
        if (msg != null) progressLabel.setText(msg);
    }

    private void connectNeon(String connStr) {
        setBusy(true, "Connecting to Neon PostgreSQL...");
        io.execute(() -> {
            try {
                NeonClient.SyncStatus st = neon.connectAndInit(connStr);
                List<NeonClient.CloudComic> list = neon.listComics();
                mainHandler.post(() -> {
                    comics.clear();
                    comics.addAll(list);
                    adapter.notifyDataSetChanged();
                    updateStatus(st);
                    updateVisibility();
                    setBusy(false, null);
                    Toast.makeText(this, "Connected to Neon!", Toast.LENGTH_SHORT).show();
                });
            } catch (Exception e) {
                mainHandler.post(() -> {
                    setBusy(false, null);
                    Toast.makeText(this, "Connection failed: " + e.getMessage(), Toast.LENGTH_LONG).show();
                });
            }
        });
    }

    private void refreshLibrary() {
        setBusy(true, "Syncing Cloud Library...");
        io.execute(() -> {
            try {
                NeonClient.SyncStatus st = neon.fetchStatus();
                List<NeonClient.CloudComic> list = neon.listComics();
                mainHandler.post(() -> {
                    comics.clear();
                    comics.addAll(list);
                    adapter.notifyDataSetChanged();
                    updateStatus(st);
                    updateVisibility();
                    setBusy(false, null);
                });
            } catch (Exception e) {
                mainHandler.post(() -> {
                    setBusy(false, null);
                    statusSubtitle.setText("Sync error: " + e.getMessage());
                });
            }
        });
    }

    private void updateStatus(NeonClient.SyncStatus st) {
        this.canWrite = st.canWrite;
        if (uploadBtn != null) {
            uploadBtn.setVisibility(st.canWrite ? View.VISIBLE : View.GONE);
        }
        double mb = st.storageBytes / (1024.0 * 1024.0);
        String mode = st.canWrite ? "Admin" : "Read-Only";
        statusSubtitle.setText(String.format(Locale.US, "%s · %d comics · %.1f MB / 512 MB", mode, st.comicCount, mb));
    }

    private void openComic(NeonClient.CloudComic comic) {
        Intent intent = new Intent(this, ReaderActivity.class);
        intent.putExtra(ReaderActivity.EXTRA_COMIC_ID, comic.id);
        intent.putExtra(ReaderActivity.EXTRA_TITLE, comic.title);
        intent.putExtra(ReaderActivity.EXTRA_START_PAGE, comic.isCompleted ? 0 : comic.lastPageIndex);
        intent.putExtra(ReaderActivity.EXTRA_START_PANEL, comic.isCompleted ? 0 : comic.lastPanelIndex);
        startActivity(intent);
    }

    private void pickCbzToUpload() {
        if (!neon.isConfigured()) {
            Toast.makeText(this, "Connect your Neon database first.", Toast.LENGTH_SHORT).show();
            return;
        }
        Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
        intent.addCategory(Intent.CATEGORY_OPENABLE);
        intent.setType("*/*");
        startActivityForResult(intent, REQ_PICK_CBZ);
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode == REQ_PICK_CBZ && resultCode == RESULT_OK && data != null && data.getData() != null) {
            Uri uri = data.getData();
            String name = resolveFileName(uri);
            setBusy(true, "Uploading " + name + "...");
            io.execute(() -> {
                try {
                    neon.uploadLocalCbz(getContentResolver(), uri, name, (pct, msg) ->
                        mainHandler.post(() -> setBusy(true, msg + " (" + pct + "%)"))
                    );
                    mainHandler.post(this::refreshLibrary);
                } catch (Exception e) {
                    mainHandler.post(() -> {
                        setBusy(false, null);
                        Toast.makeText(this, "Upload failed: " + e.getMessage(), Toast.LENGTH_LONG).show();
                    });
                }
            });
        }
    }

    private String resolveFileName(Uri uri) {
        try (Cursor c = getContentResolver().query(uri, null, null, null, null)) {
            if (c != null && c.moveToFirst()) {
                int idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME);
                if (idx >= 0) return c.getString(idx);
            }
        } catch (Exception ignored) {}
        return "Uploaded Comic.cbz";
    }

    private void showNeonSettingsDialog() {
        EditText edit = new EditText(this);
        if (neon.isUsingCustomConnection()) {
            edit.setText(neon.getConnectionString());
        }
        edit.setHint("Paste owner Neon URL to unlock uploads");
        edit.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD);

        String msg = canWrite
            ? "Admin mode active: you can upload and delete comics. Switch back to Read-Only anytime."
            : "Read-Only mode active: everyone can read uploaded comics. Paste your private Owner Neon string to unlock uploads on this device.";

        new AlertDialog.Builder(this)
            .setTitle(canWrite ? "Admin Cloud Access" : "Cloud Connection & Owner Sign-In")
            .setMessage(msg)
            .setView(edit)
            .setPositiveButton(canWrite ? "Update" : "Unlock Admin", (d, w) -> {
                String val = edit.getText().toString().trim();
                if (!val.isEmpty()) connectNeon(val);
            })
            .setNeutralButton("Read-Only Mode", (d, w) -> {
                neon.resetToReadOnlyDefault();
                canWrite = false;
                updateVisibility();
                refreshLibrary();
            })
            .setNegativeButton("Cancel", null)
            .show();
    }

    private void confirmDelete(NeonClient.CloudComic comic) {
        new AlertDialog.Builder(this)
            .setTitle("Delete from Cloud?")
            .setMessage("Remove \"" + comic.title + "\" from your Neon database?")
            .setPositiveButton("Delete", (d, w) -> {
                setBusy(true, "Deleting " + comic.title + "...");
                io.execute(() -> {
                    try {
                        neon.deleteComic(comic.id);
                        mainHandler.post(this::refreshLibrary);
                    } catch (Exception e) {
                        mainHandler.post(() -> {
                            setBusy(false, null);
                            Toast.makeText(this, "Delete failed: " + e.getMessage(), Toast.LENGTH_SHORT).show();
                        });
                    }
                });
            })
            .setNegativeButton("Cancel", null)
            .show();
    }

    private final class ComicGridAdapter extends BaseAdapter {
        @Override public int getCount() { return comics.size(); }
        @Override public Object getItem(int position) { return comics.get(position); }
        @Override public long getItemId(int position) { return position; }

        @Override
        public View getView(int position, View convertView, ViewGroup parent) {
            NeonClient.CloudComic c = comics.get(position);

            LinearLayout card = new LinearLayout(MainActivity.this);
            card.setOrientation(LinearLayout.VERTICAL);
            GradientDrawable bg = new GradientDrawable();
            bg.setColor(Color.rgb(22, 24, 32));
            bg.setCornerRadius(dp(12));
            bg.setStroke(dp(1), Color.argb(26, 255, 255, 255));
            card.setBackground(bg);
            card.setPadding(dp(8), dp(8), dp(8), dp(10));

            int screenW = getResources().getDisplayMetrics().widthPixels;
            int cardCoverW = Math.max(dp(120), (screenW - dp(16 * 2 + 14)) / 2 - dp(16));
            int cardCoverH = Math.round(cardCoverW * 1.5f);

            FrameLayout coverBox = new FrameLayout(MainActivity.this);
            ImageView iv = new ImageView(MainActivity.this);
            iv.setScaleType(ImageView.ScaleType.CENTER_CROP);
            iv.setBackgroundColor(Color.rgb(30, 33, 44));
            Bitmap bmp = coverCache.get(c.id);
            if (bmp == null && c.coverB64 != null && !c.coverB64.isEmpty()) {
                try {
                    byte[] raw = Base64.decode(c.coverB64, Base64.DEFAULT);
                    bmp = BitmapFactory.decodeByteArray(raw, 0, raw.length);
                    if (bmp != null) coverCache.put(c.id, bmp);
                } catch (Exception ignored) {}
            }
            if (bmp != null) iv.setImageBitmap(bmp);
            coverBox.addView(iv, new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, cardCoverH));

            TextView badge = new TextView(MainActivity.this);
            badge.setText(c.format);
            badge.setTextColor(Color.WHITE);
            badge.setTextSize(10);
            badge.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
            badge.setPadding(dp(7), dp(3), dp(7), dp(3));
            GradientDrawable bbg = new GradientDrawable();
            bbg.setColor(Color.argb(190, 0, 0, 0));
            bbg.setCornerRadius(dp(10));
            badge.setBackground(bbg);
            FrameLayout.LayoutParams badgeLp = new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.WRAP_CONTENT, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.TOP | Gravity.END);
            badgeLp.setMargins(0, dp(6), dp(6), 0);
            coverBox.addView(badge, badgeLp);

            card.addView(coverBox, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, cardCoverH));

            TextView title = new TextView(MainActivity.this);
            title.setText(c.title);
            title.setTextColor(Color.WHITE);
            title.setTextSize(13.5f);
            title.setTypeface(Typeface.DEFAULT_BOLD);
            title.setMaxLines(2);
            title.setPadding(dp(2), dp(8), dp(2), dp(2));
            card.addView(title);

            TextView meta = new TextView(MainActivity.this);
            if (c.isCompleted) {
                meta.setText("Finished · " + c.pageCount + "p");
                meta.setTextColor(Color.rgb(84, 214, 128));
            } else if (c.lastPageIndex > 0) {
                meta.setText("Page " + (c.lastPageIndex + 1) + "/" + c.pageCount + " · " + c.progressPercent() + "%");
                meta.setTextColor(Color.rgb(255, 138, 43));
            } else {
                meta.setText(c.pageCount + " pages");
                meta.setTextColor(Color.rgb(156, 162, 178));
            }
            meta.setTextSize(11.5f);
            meta.setPadding(dp(2), 0, dp(2), 0);
            card.addView(meta);

            return card;
        }
    }

    private Button pillButton(String text, int bgColor, int fgColor) {
        Button b = new Button(this);
        b.setText(text);
        b.setAllCaps(false);
        b.setTextColor(fgColor);
        b.setTextSize(12.5f);
        b.setMinimumWidth(0);
        b.setMinimumHeight(0);
        b.setPadding(dp(14), dp(7), dp(14), dp(7));
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(bgColor);
        bg.setCornerRadius(dp(18));
        b.setBackground(bg);
        return b;
    }

    private int dp(int v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }
}
