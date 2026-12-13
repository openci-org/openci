package com.example.dashboard;

import android.app.Instrumentation;
import android.content.Context;
import androidx.test.platform.app.InstrumentationRegistry;
import androidx.test.rule.ActivityTestRule;
import dev.flutter.plugins.integration_test.FlutterTestRunner;
import io.flutter.FlutterInjector;
import io.flutter.embedding.engine.loader.FlutterLoader;
import org.junit.Rule;
import org.junit.runner.RunWith;

@RunWith(FlutterTestRunner.class)
public class DashboardTest {
    @Rule
    public ActivityTestRule<MainActivity> rule =
            new ActivityTestRule<MainActivity>(MainActivity.class, true, false) {
                @Override
                protected void beforeActivityLaunched() {
                    // Use Skia on headless Mesa before the activity starts the engine.
                    Instrumentation test = InstrumentationRegistry.getInstrumentation();
                    test.runOnMainSync(() -> {
                        FlutterLoader loader = FlutterInjector.instance().flutterLoader();
                        Context app = test.getTargetContext().getApplicationContext();
                        loader.startInitialization(app);
                        loader.ensureInitializationComplete(app, new String[]{"--enable-impeller=false"});
                    });
                }
            };
}
