package com.panelflow.android;

import android.animation.ValueAnimator;
import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.view.GestureDetector;
import android.view.MotionEvent;
import android.view.ScaleGestureDetector;
import android.view.View;
import android.view.animation.DecelerateInterpolator;
import android.widget.OverScroller;

/**
 * High-performance touch comic canvas supporting:
 * - SPOTLIGHT / PANEL FOCUS (smooth animated camera pan & zoom using Mac RF-DETR panels!)
 * - NORMAL FIT HEIGHT (pinch zoom, drag pan, double-tap zoom, swipe left/right to turn page)
 * - FIT WIDTH (fills phone width, smooth inertial vertical scroll!)
 */
public final class ComicCanvasView extends View {

    public enum ViewMode {
        SPOTLIGHT,
        FIT_HEIGHT,
        FIT_WIDTH
    }

    public interface InteractionListener {
        void onNext();
        void onPrevious();
        void onToggleHud();
    }

    private Bitmap bitmap;
    private ViewMode mode = ViewMode.FIT_HEIGHT;
    private NeonClient.PanelRect activePanel = null;

    // Animated camera state for Spotlight panel focus
    private float camScale = 1f;
    private float camOffsetX = 0f;
    private float camOffsetY = 0f;
    private final RectF camHole = new RectF(0, 0, 1, 1);

    // Interactive zoom & pan for Fit Height / Fit Width
    private float userZoom = 1f;
    private float panX = 0f;
    private float panY = 0f;

    private final Paint bmpPaint = new Paint(Paint.FILTER_BITMAP_FLAG | Paint.ANTI_ALIAS_FLAG);
    private final Paint dimPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint borderPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path maskPath = new Path();
    private final RectF drawRect = new RectF();
    private final RectF holeScreenRect = new RectF();

    private final ScaleGestureDetector scaleDetector;
    private final GestureDetector gestureDetector;
    private final OverScroller scroller;
    private InteractionListener listener;
    private ValueAnimator cameraAnimator;

    public ComicCanvasView(Context context) {
        super(context);
        dimPaint.setColor(Color.argb(200, 9, 10, 14));
        dimPaint.setStyle(Paint.Style.FILL);
        borderPaint.setColor(Color.argb(70, 255, 255, 255));
        borderPaint.setStyle(Paint.Style.STROKE);
        borderPaint.setStrokeWidth(3f);

        scroller = new OverScroller(context);

        scaleDetector = new ScaleGestureDetector(context, new ScaleGestureDetector.SimpleOnScaleGestureListener() {
            @Override
            public boolean onScale(ScaleGestureDetector detector) {
                if (mode == ViewMode.SPOTLIGHT) return false;
                userZoom = Math.max(1f, Math.min(3.5f, userZoom * detector.getScaleFactor()));
                clampPan();
                invalidate();
                return true;
            }
        });

        gestureDetector = new GestureDetector(context, new GestureDetector.SimpleOnGestureListener() {
            @Override
            public boolean onDown(MotionEvent e) {
                scroller.forceFinished(true);
                return true;
            }

            @Override
            public boolean onSingleTapConfirmed(MotionEvent e) {
                if (listener == null) return false;
                float w = Math.max(1f, getWidth());
                float x = e.getX();
                if (mode == ViewMode.FIT_WIDTH) {
                    if (x < w * 0.16f) listener.onPrevious();
                    else if (x > w * 0.84f) listener.onNext();
                    else listener.onToggleHud();
                } else {
                    if (x < w * 0.28f) listener.onPrevious();
                    else if (x > w * 0.72f) listener.onNext();
                    else listener.onToggleHud();
                }
                return true;
            }

            @Override
            public boolean onDoubleTap(MotionEvent e) {
                if (mode == ViewMode.SPOTLIGHT) return false;
                if (userZoom > 1.05f) {
                    userZoom = 1f;
                    panX = 0f;
                    panY = mode == ViewMode.FIT_WIDTH ? topStartPanY() : 0f;
                } else {
                    userZoom = 1.9f;
                    clampPan();
                }
                invalidate();
                return true;
            }

            @Override
            public boolean onScroll(MotionEvent e1, MotionEvent e2, float distanceX, float distanceY) {
                if (mode == ViewMode.SPOTLIGHT) return false;
                if (mode == ViewMode.FIT_HEIGHT && userZoom <= 1.02f) return false;
                panX -= distanceX;
                panY -= distanceY;
                clampPan();
                invalidate();
                return true;
            }

            @Override
            public boolean onFling(MotionEvent e1, MotionEvent e2, float velocityX, float velocityY) {
                if (mode == ViewMode.SPOTLIGHT || (mode == ViewMode.FIT_HEIGHT && userZoom <= 1.02f)) {
                    if (Math.abs(velocityX) > Math.abs(velocityY) && Math.abs(velocityX) > 450) {
                        if (listener != null) {
                            if (velocityX < 0) listener.onNext();
                            else listener.onPrevious();
                        }
                        return true;
                    }
                    return false;
                }
                float[] bounds = computePanBounds();
                scroller.fling(
                    Math.round(panX), Math.round(panY),
                    Math.round(velocityX), Math.round(velocityY),
                    -Math.round(bounds[0]), Math.round(bounds[0]),
                    -Math.round(bounds[1]), Math.round(bounds[1])
                );
                postInvalidateOnAnimation();
                return true;
            }
        });
    }

    public void setInteractionListener(InteractionListener l) {
        this.listener = l;
    }

    public void setMode(ViewMode newMode) {
        if (this.mode == newMode) return;
        this.mode = newMode;
        userZoom = 1f;
        panX = 0f;
        panY = newMode == ViewMode.FIT_WIDTH ? topStartPanY() : 0f;
        if (newMode == ViewMode.SPOTLIGHT) {
            animateToActivePanel(false);
        }
        invalidate();
    }

    public ViewMode getMode() {
        return mode;
    }

    public void setPageBitmap(Bitmap newBitmap, NeonClient.PanelRect panelRect, boolean animateCamera) {
        this.bitmap = newBitmap;
        this.activePanel = panelRect;
        this.userZoom = 1f;
        this.panX = 0f;
        this.panY = mode == ViewMode.FIT_WIDTH ? topStartPanY() : 0f;
        if (mode == ViewMode.SPOTLIGHT) {
            animateToActivePanel(animateCamera);
        }
        invalidate();
    }

    public void setActivePanel(NeonClient.PanelRect panelRect, boolean animate) {
        this.activePanel = panelRect;
        if (mode == ViewMode.SPOTLIGHT) {
            animateToActivePanel(animate);
        }
        invalidate();
    }

    @Override
    protected void onSizeChanged(int w, int h, int oldw, int oldh) {
        super.onSizeChanged(w, h, oldw, oldh);
        if (mode == ViewMode.FIT_WIDTH && userZoom <= 1.02f) {
            panY = topStartPanY();
        } else if (mode == ViewMode.SPOTLIGHT) {
            animateToActivePanel(false);
        }
    }

    @Override
    public boolean onTouchEvent(MotionEvent event) {
        scaleDetector.onTouchEvent(event);
        gestureDetector.onTouchEvent(event);
        return true;
    }

    @Override
    public void computeScroll() {
        if (scroller.computeScrollOffset()) {
            panX = scroller.getCurrX();
            panY = scroller.getCurrY();
            clampPan();
            postInvalidateOnAnimation();
        }
    }

    private float[] baseDimensions() {
        float vw = Math.max(1f, getWidth());
        float vh = Math.max(1f, getHeight());
        if (bitmap == null || bitmap.getWidth() <= 0 || bitmap.getHeight() <= 0) {
            return new float[]{vw, vh};
        }
        float imgAspect = (float) bitmap.getWidth() / bitmap.getHeight();
        if (mode == ViewMode.FIT_WIDTH) {
            float w = vw;
            float h = w / imgAspect;
            return new float[]{w, h};
        }
        float viewAspect = vw / vh;
        if (imgAspect > viewAspect) {
            return new float[]{vw, vw / imgAspect};
        } else {
            return new float[]{vh * imgAspect, vh};
        }
    }

    private float topStartPanY() {
        float[] base = baseDimensions();
        float scaledH = base[1] * userZoom;
        float vh = getHeight();
        return scaledH > vh ? (scaledH - vh) * 0.5f : 0f;
    }

    private float[] computePanBounds() {
        float[] base = baseDimensions();
        float scaledW = base[0] * userZoom;
        float scaledH = base[1] * userZoom;
        float vw = getWidth();
        float vh = getHeight();
        float maxX = scaledW > vw ? (scaledW - vw) * 0.5f : 0f;
        float maxY = scaledH > vh ? (scaledH - vh) * 0.5f : 0f;
        return new float[]{maxX, maxY};
    }

    private void clampPan() {
        float[] bounds = computePanBounds();
        panX = Math.max(-bounds[0], Math.min(bounds[0], panX));
        panY = Math.max(-bounds[1], Math.min(bounds[1], panY));
    }

    private void animateToActivePanel(boolean animate) {
        if (cameraAnimator != null) cameraAnimator.cancel();
        float[] base = baseDimensions();
        float vw = Math.max(1f, getWidth());
        float vh = Math.max(1f, getHeight());

        float targetScale = 1f;
        float targetX = 0f;
        float targetY = 0f;
        RectF targetHole = new RectF(0, 0, 1, 1);

        if (activePanel != null && (activePanel.width * activePanel.height) < 0.72f) {
            float pw = Math.max(12f, base[0] * activePanel.width);
            float ph = Math.max(12f, base[1] * activePanel.height);
            float rawScale = Math.min((vw * 0.90f) / pw, (vh * 0.84f) / ph);
            targetScale = Math.max(1f, Math.min(4.8f, rawScale));
            float dx = ((activePanel.x + activePanel.width * 0.5f) - 0.5f) * base[0];
            float dy = ((activePanel.y + activePanel.height * 0.5f) - 0.5f) * base[1];
            targetX = -dx * targetScale;
            targetY = -dy * targetScale;
            targetHole.set(activePanel.x, activePanel.y, activePanel.x + activePanel.width, activePanel.y + activePanel.height);
        }

        if (!animate) {
            camScale = targetScale;
            camOffsetX = targetX;
            camOffsetY = targetY;
            camHole.set(targetHole);
            invalidate();
            return;
        }

        final float s0 = camScale, x0 = camOffsetX, y0 = camOffsetY;
        final RectF h0 = new RectF(camHole);
        final float s1 = targetScale, x1 = targetX, y1 = targetY;
        final RectF h1 = new RectF(targetHole);

        cameraAnimator = ValueAnimator.ofFloat(0f, 1f);
        cameraAnimator.setDuration(320);
        cameraAnimator.setInterpolator(new DecelerateInterpolator(2.0f));
        cameraAnimator.addUpdateListener(anim -> {
            float t = (float) anim.getAnimatedValue();
            camScale = s0 + (s1 - s0) * t;
            camOffsetX = x0 + (x1 - x0) * t;
            camOffsetY = y0 + (y1 - y0) * t;
            camHole.set(
                h0.left + (h1.left - h0.left) * t,
                h0.top + (h1.top - h0.top) * t,
                h0.right + (h1.right - h0.right) * t,
                h0.bottom + (h1.bottom - h0.bottom) * t
            );
            invalidate();
        });
        cameraAnimator.start();
    }

    @Override
    protected void onDraw(Canvas canvas) {
        canvas.drawColor(Color.rgb(12, 13, 17));
        if (bitmap == null || bitmap.isRecycled()) return;

        float[] base = baseDimensions();
        float vw = getWidth();
        float vh = getHeight();

        float scale = mode == ViewMode.SPOTLIGHT ? camScale : userZoom;
        float ox = mode == ViewMode.SPOTLIGHT ? camOffsetX : panX;
        float oy = mode == ViewMode.SPOTLIGHT ? camOffsetY : panY;

        float drawW = base[0] * scale;
        float drawH = base[1] * scale;
        float cx = vw * 0.5f + ox;
        float cy = vh * 0.5f + oy;

        drawRect.set(cx - drawW * 0.5f, cy - drawH * 0.5f, cx + drawW * 0.5f, cy + drawH * 0.5f);
        canvas.drawBitmap(bitmap, null, drawRect, bmpPaint);

        if (mode == ViewMode.SPOTLIGHT && activePanel != null && (activePanel.width * activePanel.height) < 0.72f) {
            holeScreenRect.set(
                drawRect.left + camHole.left * drawW,
                drawRect.top + camHole.top * drawH,
                drawRect.left + camHole.right * drawW,
                drawRect.top + camHole.bottom * drawH
            );
            maskPath.reset();
            maskPath.setFillType(Path.FillType.EVEN_ODD);
            maskPath.addRect(0, 0, vw, vh, Path.Direction.CW);
            maskPath.addRoundRect(holeScreenRect, 10f, 10f, Path.Direction.CW);
            canvas.drawPath(maskPath, dimPaint);
            canvas.drawRoundRect(holeScreenRect, 10f, 10f, borderPaint);
        }
    }
}
