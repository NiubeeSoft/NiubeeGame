package niubee.smoke;

import android.app.Activity;
import android.os.Bundle;
import android.util.Log;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.SurfaceView;

// MA2 smoke activity: hands the SurfaceView's ANativeWindow to the native host
// (nh_init_android) and drives a capped frame loop (begin/instances/lights/
// present) on a worker thread. What "works" here = a visible frame on device:
// three instanced atlas quads plus one additive glow over the clear color.
public class MainActivity extends Activity {
    static {
        System.loadLibrary("niubee");
    }

    private native int nativeInit(Surface s, int w, int h);
    private native int nativeFrame();
    private native void nativeTouch(int[] xs, int[] ys);
    private native void nativePause();
    private native void nativeResume();

    private volatile boolean loopRunning = false;

    // MA3: touch -> native zone mirror (glow follows the stick; btn_a beeps).
    @Override
    public boolean onTouchEvent(android.view.MotionEvent ev) {
        int n = ev.getPointerCount();
        if (n > 8) n = 8;
        int[] xs = new int[n];
        int[] ys = new int[n];
        for (int i = 0; i < n; i++) {
            xs[i] = (int) ev.getX(i);
            ys[i] = (int) ev.getY(i);
        }
        nativeTouch(xs, ys);
        return true;
    }

    @Override
    protected void onPause() {
        super.onPause();
        nativePause();
    }

    @Override
    protected void onResume() {
        super.onResume();
        nativeResume();
        startLoop();
    }

    // The native pause gate makes a stray restart harmless: while paused
    // nativeFrame returns non-zero and the loop exits immediately.
    private void startLoop() {
        if (loopRunning) return;
        loopRunning = true;
        Thread t = new Thread(new Runnable() {
            @Override
            public void run() {
                for (int i = 0; i < 60; i++) {
                    if (nativeFrame() != 0) break;
                    try {
                        Thread.sleep(16);
                    } catch (InterruptedException e) {
                        break;
                    }
                }
                loopRunning = false;
                Log.i("niubee-smoke", "smoke loop finished");
            }
        }, "niubee-smoke");
        t.start();
    }

    @Override
    public void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        final SurfaceView sv = new SurfaceView(this);
        setContentView(sv);
        sv.getHolder().addCallback(new SurfaceHolder.Callback() {
            @Override
            public void surfaceCreated(SurfaceHolder holder) {
                Surface s = holder.getSurface();
                int w = holder.getSurfaceFrame().width();
                int h = holder.getSurfaceFrame().height();
                final int rc = nativeInit(s, w, h);
                Log.i("niubee-smoke", "nativeInit rc=" + rc + " size=" + w + "x" + h);
                if (rc != 0) return;
                startLoop();
            }

            @Override
            public void surfaceChanged(SurfaceHolder holder, int format, int w, int h) {
            }

            @Override
            public void surfaceDestroyed(SurfaceHolder holder) {
            }
        });
    }
}
