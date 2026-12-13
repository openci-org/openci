package com.example.dashboard;

import android.app.Activity;
import android.graphics.Bitmap;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.Looper;
import android.view.PixelCopy;
import android.view.SurfaceView;
import android.view.View;
import android.view.ViewGroup;
import androidx.test.platform.app.InstrumentationRegistry;
import androidx.test.rule.ActivityTestRule;
import io.flutter.FlutterInjector;
import io.flutter.embedding.engine.loader.FlutterLoader;
import dev.flutter.plugins.integration_test.FlutterTestRunner;
import java.io.File;
import java.io.FileOutputStream;
import org.junit.Rule;
import org.junit.runner.RunWith;

@RunWith(FlutterTestRunner.class)
public class DashboardTest {
  @Rule public ActivityTestRule<MainActivity> rule =
      new ActivityTestRule<MainActivity>(MainActivity.class, true, false) {
        @Override protected void beforeActivityLaunched() {
          android.util.Log.w("DroidSimProbe", "Launching Flutter activity");
          if (!"true".equals(InstrumentationRegistry.getArguments().getString("software"))) return;
          android.app.Instrumentation test = InstrumentationRegistry.getInstrumentation();
          test.runOnMainSync(() -> {
            FlutterLoader loader = FlutterInjector.instance().flutterLoader();
            android.content.Context app = test.getTargetContext().getApplicationContext();
            loader.startInitialization(app);
            loader.ensureInitializationComplete(app,
                new String[] {"--enable-impeller=false"});
          });
        }

        @Override protected void afterActivityLaunched() {
          android.util.Log.w("DroidSimProbe", "Activity launched");
          Activity a = getActivity();
          File dir = new File(a.getFilesDir(), "capture-" + System.currentTimeMillis());
          dir.mkdirs();
          HandlerThread worker = new HandlerThread("FrameWriter");
          worker.start();
          Handler io = new Handler(worker.getLooper());
          Handler ui = new Handler(Looper.getMainLooper());
          ui.post(new Runnable() {
            int attempts = 0;

            @Override public void run() {
              if (a.isFinishing() || a.isDestroyed() || attempts++ >= 1500) {
                worker.quitSafely();
                return;
              }
              SurfaceView view = findSurface(a.getWindow().getDecorView());
              if (view == null || !view.getHolder().getSurface().isValid()) {
                ui.postDelayed(this, 40);
                return;
              }
              long t = System.nanoTime();
              Bitmap frame = Bitmap.createBitmap(540, 1200, Bitmap.Config.ARGB_8888);
              PixelCopy.request(view, frame, status -> {
                if (status == PixelCopy.SUCCESS) {
                  try (FileOutputStream stream = new FileOutputStream(new File(dir, t + ".png"))) {
                    frame.compress(Bitmap.CompressFormat.PNG, 100, stream);
                  } catch (Exception err) {
                    android.util.Log.e("Recorder", "Could not write frame", err);
                  }
                } else if (attempts < 10) {
                  android.util.Log.e("Recorder", "PixelCopy status " + status);
                }
                frame.recycle();
                ui.postDelayed(this, Math.max(1L, 100L - (System.nanoTime() - t) / 1000000L));
              }, io);
            }
          });
        }
      };

  private static SurfaceView findSurface(View v) {
    if (v instanceof SurfaceView) return (SurfaceView) v;
    if (v instanceof ViewGroup) {
      ViewGroup group = (ViewGroup) v;
      for (int i = 0; i < group.getChildCount(); i++) {
        SurfaceView result = findSurface(group.getChildAt(i));
        if (result != null) return result;
      }
    }
    return null;
  }
}
