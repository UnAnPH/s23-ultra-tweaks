package s23tweaks;

import android.content.ComponentName;
import android.os.IBinder;
import android.system.Os;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;

/**
 * The aaextras tweak's helper: keeps YouTube's Android Auto entry (its CarLauncherActivity alias) enabled.
 *
 * <p>YouTube turns the alias off at each start of its process unless two of its server flags are on, and Android
 * Auto then doesn't list YouTube (and crashes if it launches the alias while it's off). {@code pm enable} would kill
 * YouTube, so this calls IPackageManager.setComponentEnabledSetting(component, ENABLED, DONT_KILL_APP, user 0,
 * "shell:" + uid) itself, as pm does but with DONT_KILL_APP. The method is found by name and parameter types through
 * the AIDL proxy, so no transaction number is assumed: on a firmware where the method differs it says so and exits 4.
 *
 * <p>Run as root by tweaks.sh's aaxwatch daemon:
 * {@code app_process /system/bin --nice-name=s23tweaks_aayt s23tweaks.AaYouTube once|burst}. "once" checks once;
 * "burst" checks at 0.3, 1, 2, 4, 8, 16 and 31 s, after YouTube's process started (when it turns the alias off).
 * It writes only when the alias isn't enabled, and prints a line only then (seconds since boot first, as
 * tweaks.sh's log lines). Exit codes: 0 done, 1 an error, 4 this firmware lacks the API, 5 YouTube or its alias
 * isn't there.
 */
public final class AaYouTube {
    static final String PKG = "com.google.android.youtube";
    static final String CLS = "com.google.android.apps.youtube.app.watchwhile.CarLauncherActivity";
    static final int ENABLED = 1;          // PackageManager.COMPONENT_ENABLED_STATE_ENABLED
    static final int DONT_KILL_APP = 1;    // PackageManager.DONT_KILL_APP
    static final long[] BURST_MS = {300, 700, 1000, 2000, 4000, 8000, 15000};   // the gaps: 0.3 s ... 31 s in all

    public static void main(String[] args) {
        boolean burst = args.length > 0 && args[0].equals("burst");
        ComponentName cn = new ComponentName(PKG, CLS);
        try {
            IBinder b = (IBinder) Class.forName("android.os.ServiceManager").getMethod("checkService", String.class).invoke(null, "package");
            if (b == null) {
                Aa60.line("aaextras: the package manager doesn't answer; YouTube's Android Auto entry not checked");
                System.exit(1);
            }
            Object pm = Class.forName("android.content.pm.IPackageManager$Stub").getMethod("asInterface", IBinder.class).invoke(null, b);
            Method get = pm.getClass().getMethod("getComponentEnabledSetting", ComponentName.class, int.class);
            Method set = pm.getClass().getMethod("setComponentEnabledSetting", ComponentName.class, int.class, int.class, int.class, String.class);
            String caller = "shell:" + Os.getuid();
            for (int k = 0; k < (burst ? BURST_MS.length : 1); k++) {
                if (burst) Thread.sleep(BURST_MS[k]);
                int state;
                try {
                    state = (Integer) get.invoke(pm, cn, 0);
                } catch (InvocationTargetException e) {
                    if (e.getCause() instanceof IllegalArgumentException) {   // no such package or component
                        Aa60.line("aaextras: YouTube has no " + CLS + " here (" + e.getCause().getMessage() + ")");
                        System.exit(5);
                    }
                    throw e;
                }
                if (state == ENABLED) continue;
                set.invoke(pm, cn, ENABLED, DONT_KILL_APP, 0, caller);
                Aa60.line("aaextras: YouTube's Android Auto entry was " + (state == 0 ? "at its default" : "off (state " + state + ")")
                        + "; enabled again");
            }
            System.exit(0);
        } catch (NoSuchMethodException | ClassNotFoundException e) {
            Aa60.line("aaextras: this firmware lacks " + e.getMessage());
            System.exit(4);
        } catch (Throwable t) {
            Aa60.line("aaextras: error: " + (t instanceof InvocationTargetException ? t.getCause() : t));
            System.exit(1);
        }
    }
}
