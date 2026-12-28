package app.bible.study;

import android.app.Activity;
import android.appwidget.AppWidgetManager;
import android.content.ClipData;
import android.content.ComponentName;
import android.content.Intent;
import android.net.Uri;
import android.os.Build;
import android.speech.tts.TextToSpeech;
import java.util.Locale;
import android.webkit.JavascriptInterface;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;

/** Second bridge for the web app (window.AndroidExtras): the home-screen widget, sending the app to someone, and
 *  reading Hebrew and Greek words aloud with the phone's own text-to-speech voices. */
public class Extras implements TextToSpeech.OnInitListener {
    final Activity a;
    Extras(Activity a) { this.a = a; }

    @JavascriptInterface public int version() { return 2; }

    // ---- text to speech (the phone's voices: modern Hebrew and modern Greek pronunciation)
    TextToSpeech tts; int ttsState = 0; // 0 not started, 1 starting, 2 ready, -1 no engine
    void ttsStart() {
        if (ttsState != 0) return; ttsState = 1;
        try { tts = new TextToSpeech(a.getApplicationContext(), this); }
        catch (Exception e) { ttsState = -1; }
    }
    public void onInit(int st) { ttsState = st == TextToSpeech.SUCCESS ? 2 : -1; }
    static Locale loc(String lang) { return "he".equals(lang) ? new Locale("iw", "IL") : "el".equals(lang) ? new Locale("el", "GR") : Locale.ENGLISH; }
    /** 2 = a voice is ready for this language, 1 = still starting, 0 = the voice needs downloading, -1 = no speech on this phone */
    @JavascriptInterface public int ttsReady(String lang) {
        ttsStart();
        if (ttsState != 2) return ttsState == 1 ? 1 : -1;
        try { int r = tts.isLanguageAvailable(loc(lang)); return r >= TextToSpeech.LANG_AVAILABLE ? 2 : r == TextToSpeech.LANG_MISSING_DATA ? 0 : -1; } catch (Exception e) { return -1; }
    }
    @JavascriptInterface public boolean speak(String text, String lang, float rate) {
        ttsStart();
        if (ttsState != 2 || text == null || text.length() > 500) return false;
        try {
            if (tts.setLanguage(loc(lang)) < TextToSpeech.LANG_AVAILABLE) return false;
            tts.setSpeechRate(rate > 0.2f && rate < 2f ? rate : 0.8f);
            return tts.speak(text, TextToSpeech.QUEUE_FLUSH, null, "w") == TextToSpeech.SUCCESS;
        } catch (Exception e) { return false; }
    }
    /** opens the phone's screen for downloading speech voices */
    @JavascriptInterface public void ttsInstall() {
        try { a.startActivity(new Intent(TextToSpeech.Engine.ACTION_INSTALL_TTS_DATA).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); } catch (Exception e) {
            try { a.startActivity(new Intent("com.android.settings.TTS_SETTINGS").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); } catch (Exception e2) { }
        }
    }

    /** {cont:"Genesis 3", plan:"Day 4 of 30 · John 4", planRef:"John 4", streak:12, words:[{d:"2026-12-28", o:"ἀγάπη", t:"agapē", m:"love", s:"G26"}]} */
    @JavascriptInterface public void setWidget(String json) {
        if (json == null || json.length() > 16000) return;
        VerseWidget.prefs(a).edit().putString("data", json).apply();
        VerseWidget.updateAll(a);
    }

    @JavascriptInterface public int widgetCount() {
        try { return AppWidgetManager.getInstance(a).getAppWidgetIds(new ComponentName(a, VerseWidget.class)).length; } catch (Exception e) { return 0; }
    }

    /** asks the launcher to put the widget on the home screen (Android 8+, launchers that allow it) */
    @JavascriptInterface public boolean addWidget() {
        try {
            if (Build.VERSION.SDK_INT < 26) return false;
            AppWidgetManager m = AppWidgetManager.getInstance(a);
            if (!m.isRequestPinAppWidgetSupported()) return false;
            return m.requestPinAppWidget(new ComponentName(a, VerseWidget.class), null, null);
        } catch (Exception e) { return false; }
    }

    /** size of the installed app in bytes, for the "send the app" screen */
    @JavascriptInterface public long appSize() {
        try { return new File(a.getApplicationInfo().sourceDir).length(); } catch (Exception e) { return 0; }
    }

    /** copies this phone's installed app to a file and opens the share sheet (Quick Share, Bluetooth, WhatsApp, Files...) */
    @JavascriptInterface public boolean shareApp() {
        try {
            File dir = new File(a.getCacheDir(), "apk");
            dir.mkdirs();
            File out = new File(dir, "UpshiftsBible.apk");
            File src = new File(a.getApplicationInfo().sourceDir);
            if (!out.isFile() || out.length() != src.length() || out.lastModified() < src.lastModified()) {
                File tmp = new File(dir, "UpshiftsBible.apk.part");
                InputStream in = new FileInputStream(src);
                OutputStream os = new FileOutputStream(tmp);
                try {
                    byte[] b = new byte[1 << 16];
                    int n;
                    while ((n = in.read(b)) > 0) os.write(b, 0, n);
                } finally { in.close(); os.close(); }
                out.delete();
                if (!tmp.renameTo(out)) return false;
            }
            final Uri u = Uri.parse("content://" + ApkProvider.AUTH + "/UpshiftsBible.apk");
            a.runOnUiThread(new ShareRun(a, u));
            return true;
        } catch (Exception e) { return false; }
    }
}

class ShareRun implements Runnable {
    final Activity a; final Uri u;
    ShareRun(Activity a, Uri u) { this.a = a; this.u = u; }
    public void run() {
        try {
            Intent s = new Intent(Intent.ACTION_SEND).setType(ApkProvider.MIME).putExtra(Intent.EXTRA_STREAM, u)
                .putExtra(Intent.EXTRA_SUBJECT, "Upshifts Bible").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            s.setClipData(ClipData.newRawUri("Upshifts Bible", u));
            a.startActivity(Intent.createChooser(s, "Send Upshifts Bible").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION));
        } catch (Exception e) { }
    }
}
