package s23tweaks;

import android.os.Binder;
import android.os.IBinder;
import android.os.RemoteException;
import android.system.ErrnoException;
import android.system.Os;
import java.io.FileInputStream;
import java.io.IOException;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/**
 * The aa60 tweak's helper: Android Auto at 60 fps while the phone shows Always On Display.
 *
 * <p>On Always On Display, SystemUI's AOD plugin holds Samsung's RefreshRateMaxLimitToken at 30 Hz
 * (PluginAODManager), a global vote at PRIORITY_REFRESH_RATE_MAX_LIMIT (1). SurfaceFlinger then composes every
 * display at 30 Hz, Android Auto's virtual display too. A RefreshRateMinLimitToken is a vote at
 * PRIORITY_REFRESH_RATE_MIN_LIMIT (2), which outranks it: while Android Auto projects, this holds one at 60 Hz.
 *
 * <p>Started by tweaks.sh's aawatch daemon while Android Auto's car process runs, as
 * {@code app_process /system/bin --nice-name=s23tweaks_aa60 s23tweaks.Aa60 [Hz]}. It needs uid 1000:
 * DisplayManagerService.BinderService.isAllowedRefreshRateToken() wants checkSignatures(1000, caller) == 0.
 * Every 2 s it asks IUiModeManager.getActiveProjectionTypes() for PROJECTION_TYPE_AUTOMOTIVE and holds the
 * token only while that is set. It ends when its stdin reaches end of file (aawatch closes the pipe), releasing
 * the token first. If it dies some other way (SIGTERM, SIGKILL), system_server drops the vote by itself: the
 * token is linked to the death of the binder this passes (RefreshRateToken is an IBinder.DeathRecipient).
 *
 * <p>Hidden APIs are reached by reflection only, so it builds against the public android.jar. One line per
 * change on stdout, prefixed with the seconds since boot as tweaks.sh's log lines are. Exit codes, read by
 * aawatch: 0 asked to stop, 1 an error, 2 not uid 1000 and couldn't become it, 3 the display service refused
 * the token, 4 this firmware lacks an API it uses.
 */
public final class Aa60 {
    static final String TAG = "s23tweaks_aa60";
    static final int SYSTEM_UID = 1000;
    static final int PROJECTION_TYPE_AUTOMOTIVE = 1;   // UiModeManager.PROJECTION_TYPE_AUTOMOTIVE
    static final long TICK_MS = 2000;
    static final int EXIT_OK = 0, EXIT_ERROR = 1, EXIT_UID = 2, EXIT_REFUSED = 3, EXIT_NO_API = 4;

    public static void main(String[] args) {
        int hz = 60;
        if (args.length > 0) {
            try {
                hz = Integer.parseInt(args[0]);
            } catch (NumberFormatException e) {
                hz = -1;
            }
            if (hz < 1 || hz > 240) {
                say("error: the refresh rate must be 1-240 Hz, not " + args[0]);
                System.exit(EXIT_ERROR);
            }
        }
        int uid = Os.getuid();
        if (uid == 0) System.exit(asSystem(args));
        if (uid != SYSTEM_UID) {
            say("error: running as uid " + uid + "; the display service takes this token only from uid 1000 (system)");
            System.exit(EXIT_UID);
        }
        System.exit(new Aa60(hz).run());
    }

    /**
     * Started as root: become uid 1000 and run again in a new process. Not in this one: app_process opened the
     * binder driver before main(), and the driver keeps the credentials the file was opened with, so system_server
     * would still see uid 0 here. The child inherits stdin, so closing the pipe still stops it.
     */
    @SuppressWarnings("deprecation")   // Os.setuid/setgid: deprecated for apps, still what a root process uses
    static int asSystem(String[] args) {
        try {
            Os.setgid(SYSTEM_UID);
            Os.setuid(SYSTEM_UID);
        } catch (ErrnoException e) {
            say("error: started as root and couldn't switch to uid 1000: " + e.getMessage());
            return EXIT_UID;
        }
        if (Os.getuid() != SYSTEM_UID) {
            say("error: started as root and still uid " + Os.getuid() + " after setuid(1000)");
            return EXIT_UID;
        }
        List<String> cmd = new ArrayList<>();
        cmd.add("/system/bin/app_process");
        cmd.add("/system/bin");
        cmd.add("--nice-name=" + TAG);
        cmd.add(Aa60.class.getName());
        for (String a : args) cmd.add(a);
        try {
            Process p = new ProcessBuilder(cmd).inheritIO().start();   // CLASSPATH comes with the environment
            return p.waitFor();
        } catch (IOException | InterruptedException e) {
            say("error: couldn't start the helper as uid 1000: " + e);
            return EXIT_ERROR;
        }
    }

    final int hz;
    final Thread main = Thread.currentThread();
    volatile boolean stop;
    volatile String stopWhy = "the helper is ending";
    IBinder dmBinder;   // the display service: IDisplayManager
    Object dm;
    Method acquire;
    IBinder uiBinder;   // the uimode service: IUiModeManager
    Object ui;
    Method projectionTypes;
    Object token;       // the IRefreshRateToken held, or null
    Binder owner;       // the binder the display service watches for this helper's death

    Aa60(int hz) {
        this.hz = hz;
    }

    int run() {
        Thread in = new Thread(() -> {
            try {
                byte[] b = new byte[64];
                while (System.in.read(b) >= 0) { }
            } catch (IOException ignored) {
            }
            stopWhy = "the watcher closed the pipe (Android Auto's car process ended, or the tweak was turned off)";
            stop = true;
            main.interrupt();
        }, "aa60-stdin");
        in.setDaemon(true);
        in.start();
        Runtime.getRuntime().addShutdownHook(new Thread(() -> release(stopWhy)));
        say("ready (uid " + Os.getuid() + ", pid " + Os.getpid() + "): a " + hz + " Hz minimum while Android Auto projects");
        int rc = EXIT_OK;
        try {
            while (!stop) {
                int types = projectionTypes();   // -1: the framework didn't answer (keep what's held)
                if (token != null && !dmBinder.pingBinder()) {
                    synchronized (this) { token = null; owner = null; }
                    dm = null;
                    say("off: the display service went away (framework restart), and the vote with it");
                }
                boolean auto = types >= 0 && (types & PROJECTION_TYPE_AUTOMOTIVE) != 0;
                if (auto && token == null) {
                    rc = hold(types);
                    if (rc != EXIT_OK) return rc;
                } else if (types >= 0 && !auto && token != null) {
                    release("Android Auto stopped projecting");
                }
                try {
                    Thread.sleep(TICK_MS);
                } catch (InterruptedException e) {
                    // stop was set
                }
            }
        } catch (NoSuchMethodException | ClassNotFoundException e) {
            say("error: this firmware lacks " + e.getMessage());
            rc = EXIT_NO_API;
        } catch (Throwable t) {
            say("error: " + (t instanceof InvocationTargetException ? t.getCause() : t));
            rc = EXIT_ERROR;
        } finally {
            release(stopWhy);
        }
        return rc;
    }

    /** The active projection types, or -1 when the uimode service can't be reached now. */
    int projectionTypes() throws ReflectiveOperationException {
        if (ui == null) {
            uiBinder = service("uimode");
            if (uiBinder == null) return -1;
            ui = asInterface("android.app.IUiModeManager", uiBinder);
            projectionTypes = ui.getClass().getMethod("getActiveProjectionTypes");
        }
        try {
            return (Integer) projectionTypes.invoke(ui);
        } catch (InvocationTargetException e) {
            if (!(e.getCause() instanceof RemoteException)) throw e;   // not a framework restart: give up
            ui = null;
            return -1;
        }
    }

    /** Takes the token; EXIT_OK also when the display service can't be reached now (the next tick tries again). */
    int hold(int types) throws ReflectiveOperationException {
        if (dm == null) {
            dmBinder = service("display");
            if (dmBinder == null) return EXIT_OK;
            dm = asInterface("android.hardware.display.IDisplayManager", dmBinder);
            acquire = dm.getClass().getMethod("acquireRefreshRateMinLimitToken", IBinder.class, int.class, String.class);
        }
        Binder b = new Binder();
        Object t;
        try {
            t = acquire.invoke(dm, b, hz, TAG);
        } catch (InvocationTargetException e) {
            if (!(e.getCause() instanceof RemoteException)) throw e;   // not a framework restart: give up
            dm = null;
            return EXIT_OK;
        }
        if (t == null) {
            say("error: the display service refused the token (it gives it only to callers signed as the system, uid 1000; this is uid "
                    + Os.getuid() + ")");
            return EXIT_REFUSED;
        }
        synchronized (this) {
            token = t;
            owner = b;
        }
        say("on: Android Auto is projecting (projection types 0x" + Integer.toHexString(types) + "); holding a " + hz
                + " Hz minimum refresh rate (RefreshRateMinLimitToken:" + TAG + ")");
        return EXIT_OK;
    }

    synchronized void release(String why) {
        Object t = token;
        if (t == null) return;
        token = null;
        try {
            t.getClass().getMethod("release").invoke(t);
            say("off: " + why + "; the " + hz + " Hz minimum is released");
        } catch (Throwable e) {
            Throwable c = e instanceof InvocationTargetException ? e.getCause() : e;
            say("off: " + why + "; release() failed (" + c + "), so the display service drops the vote when this helper ends");
        }
        owner = null;
    }

    static IBinder service(String name) throws ReflectiveOperationException {
        // checkService doesn't wait for a service that isn't there yet (the framework restarting)
        return (IBinder) Class.forName("android.os.ServiceManager").getMethod("checkService", String.class).invoke(null, name);
    }

    static Object asInterface(String aidl, IBinder b) throws ReflectiveOperationException {
        return Class.forName(aidl + "$Stub").getMethod("asInterface", IBinder.class).invoke(null, b);
    }

    static void say(String msg) {
        line("aa60: " + msg);
    }

    /** One line on stdout, after the seconds since boot (the form of tweaks.sh's log lines). */
    static void line(String msg) {
        String up = "?";
        try (FileInputStream f = new FileInputStream("/proc/uptime")) {
            byte[] b = new byte[64];
            int n = f.read(b);
            if (n > 0) up = new String(b, 0, n, StandardCharsets.US_ASCII).split(" ")[0];
        } catch (IOException ignored) {
        }
        System.out.println(up + " " + msg);
        System.out.flush();
    }
}
