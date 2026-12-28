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
                        Log.i("niubee-smoke", "smoke loop finished");
                    }
                }, "niubee-smoke");
                t.start();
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
