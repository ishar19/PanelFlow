package com.panelflow.android;

import android.app.Activity;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.SeekBar;
import android.widget.TextView;
import android.widget.Toast;

import java.io.File;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Full-screen Android comic reader supporting:
 * - Cloud streaming + local caching from Neon PostgreSQL
 * - Guided Panel Spotlight (with Mac RF-DETR panels), Fit Height, and Fit Width scrolling
 * - Auto-Play Slideshow and automatic Neon reading progress sync
 */
public final class ReaderActivity extends Activity {

    public static final String EXTRA_COMIC_ID = "comic_id";
    public static final String EXTRA_TITLE = "comic_title";
    public static final String EXTRA_START_PAGE = "start_page";
    public static final String EXTRA_START_PANEL = "start_panel";

    private NeonClient neon;
    private final ExecutorService io = Executors.newFixedThreadPool(2);
    private final Handler mainHandler = new Handler(Looper.getMainLooper());

    private String comicId;
    private String comicTitle;
    private List<NeonClient.PageMeta> pages = new ArrayList<>();
    private int currentPageIndex = 0;
    private int currentPanelIndex = 0;
    private boolean isPlaying = false;
    private boolean hudVisible = true;

    private ComicCanvasView canvasView;
    private LinearLayout topBar;
    private LinearLayout bottomBar;
    private TextView titleLabel;
    private TextView pageStatusLabel;
    private Button modeBtn;
    private Button playBtn;
    private SeekBar seekBar;
    private ProgressBar loadingSpinner;
    private Bitmap currentBitmap;

    private final Runnable autoPlayTick = new Runnable() {
        @Override
        public void run() {
            if (!isPlaying) return;
            stepForward(true);
            if (isPlaying) {
                mainHandler.postDelayed(this, canvasView.getMode() == ComicCanvasView.ViewMode.SPOTLIGHT ? 3000 : 5000);
            }
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);

        neon = new NeonClient(this);
        comicId = getIntent().getStringExtra(EXTRA_COMIC_ID);
        comicTitle = getIntent().getStringExtra(EXTRA_TITLE);
        currentPageIndex = Math.max(0, getIntent().getIntExtra(EXTRA_START_PAGE, 0));
        currentPanelIndex = Math.max(0, getIntent().getIntExtra(EXTRA_START_PANEL, 0));

        buildUI();
        loadComicMetadata();
    }

    @Override
    protected void onDestroy() {
        super.onDestroy();
        isPlaying = false;
        mainHandler.removeCallbacks(autoPlayTick);
        io.shutdownNow();
        if (currentBitmap != null && !currentBitmap.isRecycled()) {
            currentBitmap.recycle();
        }
    }

    private void buildUI() {
        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(Color.rgb(12, 13, 17));

        canvasView = new ComicCanvasView(this);
        canvasView.setInteractionListener(new ComicCanvasView.InteractionListener() {
            @Override public void onNext() { stepForward(false); }
            @Override public void onPrevious() { stepBackward(); }
            @Override public void onToggleHud() { toggleHud(); }
        });
        root.addView(canvasView, new FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT));

        loadingSpinner = new ProgressBar(this);
        FrameLayout.LayoutParams spinLp = new FrameLayout.LayoutParams(dp(44), dp(44), Gravity.CENTER);
        root.addView(loadingSpinner, spinLp);

        // Top HUD Bar
        topBar = new LinearLayout(this);
        topBar.setOrientation(LinearLayout.HORIZONTAL);
        topBar.setGravity(Gravity.CENTER_VERTICAL);
        topBar.setBackgroundColor(Color.argb(228, 19, 20, 26));
        topBar.setPadding(dp(12), dp(34), dp(12), dp(12));

        Button backBtn = pillButton("‹ Library", Color.argb(28, 255, 255, 255), Color.WHITE);
        backBtn.setOnClickListener(v -> finish());
        topBar.addView(backBtn);

        titleLabel = new TextView(this);
        titleLabel.setText(comicTitle != null ? comicTitle : "Comic");
        titleLabel.setTextColor(Color.WHITE);
        titleLabel.setTextSize(15);
        titleLabel.setSingleLine(true);
        titleLabel.setPadding(dp(12), 0, dp(10), 0);
        LinearLayout.LayoutParams titleLp = new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f);
        topBar.addView(titleLabel, titleLp);

        modeBtn = pillButton("Fit Height", Color.rgb(255, 138, 43), Color.BLACK);
        modeBtn.setOnClickListener(v -> cycleViewMode());
        topBar.addView(modeBtn);

        root.addView(topBar, new FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.TOP));

        // Bottom HUD Bar
        bottomBar = new LinearLayout(this);
        bottomBar.setOrientation(LinearLayout.VERTICAL);
        bottomBar.setBackgroundColor(Color.argb(228, 19, 20, 26));
        bottomBar.setPadding(dp(14), dp(10), dp(14), dp(22));

        seekBar = new SeekBar(this);
        seekBar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override public void onProgressChanged(SeekBar sb, int progress, boolean fromUser) {
                if (fromUser && progress < pages.size()) {
                    loadPage(progress, 0, false);
                }
            }
            @Override public void onStartTrackingTouch(SeekBar sb) {}
            @Override public void onStopTrackingTouch(SeekBar sb) {}
        });
        bottomBar.addView(seekBar, new LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT));

        LinearLayout controlsRow = new LinearLayout(this);
        controlsRow.setOrientation(LinearLayout.HORIZONTAL);
        controlsRow.setGravity(Gravity.CENTER_VERTICAL);
        controlsRow.setPadding(0, dp(6), 0, 0);

        pageStatusLabel = new TextView(this);
        pageStatusLabel.setTextColor(Color.rgb(215, 218, 226));
        pageStatusLabel.setTextSize(13);
        controlsRow.addView(pageStatusLabel, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f));

        Button prevBtn = pillButton("◀", Color.argb(28, 255, 255, 255), Color.WHITE);
        prevBtn.setOnClickListener(v -> stepBackward());
        controlsRow.addView(prevBtn);

        playBtn = pillButton("Play", Color.rgb(255, 138, 43), Color.BLACK);
        LinearLayout.LayoutParams playLp = new LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        playLp.setMargins(dp(8), 0, dp(8), 0);
        playBtn.setOnClickListener(v -> togglePlay());
        controlsRow.addView(playBtn, playLp);

        Button nextBtn = pillButton("▶", Color.argb(28, 255, 255, 255), Color.WHITE);
        nextBtn.setOnClickListener(v -> stepForward(false));
        controlsRow.addView(nextBtn);

        bottomBar.addView(controlsRow);
        root.addView(bottomBar, new FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM));

        setContentView(root);
    }

    private void loadComicMetadata() {
        loadingSpinner.setVisibility(View.VISIBLE);
        io.execute(() -> {
            try {
                List<NeonClient.PageMeta> meta = neon.fetchPagesMeta(comicId);
                mainHandler.post(() -> {
                    pages = meta;
                    if (pages.isEmpty()) {
                        Toast.makeText(this, "No pages found for this comic.", Toast.LENGTH_LONG).show();
                        finish();
                        return;
                    }
                    seekBar.setMax(Math.max(0, pages.size() - 1));
                    int startP = Math.min(currentPageIndex, pages.size() - 1);
                    loadPage(startP, currentPanelIndex, false);
                });
            } catch (Exception e) {
                mainHandler.post(() -> {
                    loadingSpinner.setVisibility(View.GONE);
                    Toast.makeText(this, "Failed to load comic: " + e.getMessage(), Toast.LENGTH_LONG).show();
                    finish();
                });
            }
        });
    }

    private void loadPage(int pageIdx, int panelIdx, boolean animate) {
        if (pageIdx < 0 || pageIdx >= pages.size()) return;
        currentPageIndex = pageIdx;
        NeonClient.PageMeta meta = pages.get(pageIdx);
        int maxPanel = Math.max(0, meta.panels.size() - 1);
        currentPanelIndex = Math.min(Math.max(0, panelIdx), maxPanel);

        updateStatusLabels();
        loadingSpinner.setVisibility(View.VISIBLE);

        io.execute(() -> {
            try {
                File file = neon.fetchOrCachePageFile(comicId, meta.pageIndex, getCacheDir());
                Bitmap decoded = BitmapFactory.decodeFile(file.getAbsolutePath());
                // Sync progress back to Neon in background
                neon.syncProgress(comicId, currentPageIndex, currentPanelIndex, pages.size());
                // Prefetch next page quietly
                if (pageIdx + 1 < pages.size()) {
                    try {
                        neon.fetchOrCachePageFile(comicId, pages.get(pageIdx + 1).pageIndex, getCacheDir());
                    } catch (Exception ignored) {}
                }
                mainHandler.post(() -> {
                    loadingSpinner.setVisibility(View.GONE);
                    if (decoded == null) return;
                    Bitmap old = currentBitmap;
                    currentBitmap = decoded;
                    NeonClient.PanelRect activeRect = meta.panels.isEmpty() ? null : meta.panels.get(currentPanelIndex);
                    canvasView.setPageBitmap(decoded, activeRect, animate);
                    if (old != null && old != decoded && !old.isRecycled()) old.recycle();
                });
            } catch (Exception e) {
                mainHandler.post(() -> {
                    loadingSpinner.setVisibility(View.GONE);
                    Toast.makeText(this, "Error loading page: " + e.getMessage(), Toast.LENGTH_SHORT).show();
                });
            }
        });
    }

    private void stepForward(boolean autoTriggered) {
        if (pages.isEmpty()) return;
        NeonClient.PageMeta meta = pages.get(currentPageIndex);
        if (canvasView.getMode() == ComicCanvasView.ViewMode.SPOTLIGHT
            && meta.panels.size() > 1
            && currentPanelIndex + 1 < meta.panels.size()) {
            currentPanelIndex++;
            canvasView.setActivePanel(meta.panels.get(currentPanelIndex), true);
            updateStatusLabels();
            io.execute(() -> neon.syncProgress(comicId, currentPageIndex, currentPanelIndex, pages.size()));
            return;
        }
        if (currentPageIndex + 1 < pages.size()) {
            loadPage(currentPageIndex + 1, 0, false);
        } else if (autoTriggered) {
            togglePlay();
        }
    }

    private void stepBackward() {
        if (pages.isEmpty()) return;
        NeonClient.PageMeta meta = pages.get(currentPageIndex);
        if (canvasView.getMode() == ComicCanvasView.ViewMode.SPOTLIGHT
            && currentPanelIndex > 0) {
            currentPanelIndex--;
            canvasView.setActivePanel(meta.panels.get(currentPanelIndex), true);
            updateStatusLabels();
            return;
        }
        if (currentPageIndex > 0) {
            NeonClient.PageMeta prev = pages.get(currentPageIndex - 1);
            int lastPanel = canvasView.getMode() == ComicCanvasView.ViewMode.SPOTLIGHT
                ? Math.max(0, prev.panels.size() - 1) : 0;
            loadPage(currentPageIndex - 1, lastPanel, false);
        }
    }

    private void cycleViewMode() {
        ComicCanvasView.ViewMode next;
        String label;
        switch (canvasView.getMode()) {
            case FIT_HEIGHT:
                next = ComicCanvasView.ViewMode.FIT_WIDTH;
                label = "Fit Width";
                break;
            case FIT_WIDTH:
                next = ComicCanvasView.ViewMode.SPOTLIGHT;
                label = "Spotlight";
                break;
            default:
                next = ComicCanvasView.ViewMode.FIT_HEIGHT;
                label = "Fit Height";
                break;
        }
        canvasView.setMode(next);
        modeBtn.setText(label);
        if (next == ComicCanvasView.ViewMode.SPOTLIGHT && currentPageIndex < pages.size()) {
            NeonClient.PageMeta m = pages.get(currentPageIndex);
            canvasView.setActivePanel(m.panels.isEmpty() ? null : m.panels.get(currentPanelIndex), false);
        }
        updateStatusLabels();
    }

    private void togglePlay() {
        isPlaying = !isPlaying;
        playBtn.setText(isPlaying ? "Pause" : "Play");
        mainHandler.removeCallbacks(autoPlayTick);
        if (isPlaying) {
            mainHandler.postDelayed(autoPlayTick, 2800);
        }
    }

    private void toggleHud() {
        hudVisible = !hudVisible;
        int vis = hudVisible ? View.VISIBLE : View.GONE;
        topBar.setVisibility(vis);
        bottomBar.setVisibility(vis);
    }

    private void updateStatusLabels() {
        if (pages.isEmpty()) return;
        seekBar.setProgress(currentPageIndex);
        NeonClient.PageMeta meta = pages.get(currentPageIndex);
        if (canvasView.getMode() == ComicCanvasView.ViewMode.SPOTLIGHT && !meta.panels.isEmpty()) {
            pageStatusLabel.setText("Page " + (currentPageIndex + 1) + "/" + pages.size()
                + " · Panel " + (currentPanelIndex + 1) + "/" + meta.panels.size());
        } else {
            pageStatusLabel.setText("Page " + (currentPageIndex + 1) + " / " + pages.size());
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
