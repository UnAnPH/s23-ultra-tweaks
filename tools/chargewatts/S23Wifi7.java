package com.android.systemui.statusbar;

import java.io.File;

/** s23-ultra-tweaks: the self-gating layer for the single patched SystemUI the module binds, which carries
 * the hooks of two independent tweaks. Each tweak's hook calls through here; a method returns the stock value
 * unless the module has touched that tweak's flag, so one patched SystemUI serves both and either can be off.
 *
 *  - wifi7icon: Samsung's SystemUI already maps WifiNetworkModel$WifiNetworkType.SEVENG to the Wi-Fi 7 status
 *    icon (SamsungWifiIcons.WIFI_ICON_7G -> sec_ic_wifi7_*), but WifiRepositoryImpl.toWifiNetworkModel() only
 *    ever produces 6E/6/5, so SEVENG is unreachable and an 802.11be link shows the Wi-Fi 6 icon. A one-line
 *    smali hook there calls {@link #isSeven}; true forces the type to SEVENG and the stock chain renders Wi-Fi 7.
 *  - chargewatts: {@link #cw}/{@link #cwText} wrap S23Watts so the watts line (lock screen, charging
 *    notification) is added only while that tweak is on. S23Watts itself stays unchanged, so the AOD build,
 *    which embeds it directly, is unaffected. */
public final class S23Wifi7 {
    private static final String DIR = "/data/user_de/0/com.android.systemui/files/";
    /** the module touches this while wifi7icon is on; absent = behave exactly like stock */
    private static final String WIFI7_FLAG = DIR + "s23tweaks_wifi7icon";
    /** the module touches this while chargewatts is on; absent = leave Samsung's charging line alone */
    private static final String CW_FLAG = DIR + "s23tweaks_chargewatts";
    /** android.net.wifi.ScanResult.WIFI_STANDARD_11BE (Wi-Fi 7); the highest standard the S23 reports */
    private static final int WIFI_STANDARD_11BE = 8;

    /** true if this network's Wi-Fi standard is Wi-Fi 7 and the tweak is on; any error falls back to stock */
    public static boolean isSeven(int wifiStandard) {
        try {
            return wifiStandard >= WIFI_STANDARD_11BE && new File(WIFI7_FLAG).exists();
        } catch (Throwable t) {
            return false;
        }
    }

    /** add the watts to a CharSequence line (lock screen / AOD-in-SystemUI), only while chargewatts is on */
    public static CharSequence cw(CharSequence text) {
        try {
            if (new File(CW_FLAG).exists()) return S23Watts.add(text);
        } catch (Throwable t) { }
        return text;
    }

    /** add the watts to the charging notification's String, only while chargewatts is on */
    public static String cwText(String text) {
        try {
            if (new File(CW_FLAG).exists()) return S23Watts.text(text);
        } catch (Throwable t) { }
        return text;
    }
}
