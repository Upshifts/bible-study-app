package app.bible.study;

import android.app.AlarmManager;
import android.app.PendingIntent;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Bundle;
import android.view.View;
import android.widget.RemoteViews;
import java.text.SimpleDateFormat;
import java.util.Calendar;
import java.util.Date;
import java.util.Locale;
import org.json.JSONArray;
import org.json.JSONObject;

/** Home-screen widget: today's verse (the same verses the morning notification uses, kept on the phone for 30 days ahead),
 *  and the reading the app hands over (continue reading / today's plan reading / streak). Tapping opens the app there. */
public class VerseWidget extends AppWidgetProvider {
    static final String TICK = "app.bible.study.WIDGET_TICK";

    static SharedPreferences prefs(Context c) { return c.getSharedPreferences("widget", 0); }

    static int id(Context c, String type, String name) { return c.getResources().getIdentifier(name, type, c.getPackageName()); }

    static String today() { return new SimpleDateFormat("yyyy-MM-dd", Locale.US).format(new Date()); }

    /** today's verse from the daily-verse list: {ref, text}; null when the app has not handed any over yet */
    static String[] verse(Context c) {
        try {
            JSONArray a = new JSONArray(c.getSharedPreferences("daily", 0).getString("verses", "[]"));
            String d = today();
            for (int i = 0; i < a.length(); i++) {
                JSONObject o = a.getJSONObject(i);
                if (d.equals(o.optString("d"))) return new String[]{o.optString("r"), o.optString("t")};
            }
        } catch (Exception e) { }
        return null;
    }

    static PendingIntent open(Context c, int req, String verse) {
        Intent i = new Intent(c, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        if (verse != null && !verse.isEmpty()) i.putExtra("verse", verse);
        return PendingIntent.getActivity(c, req, i, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
    }

    static RemoteViews build(Context c, int minHeightDp) {
        RemoteViews v = new RemoteViews(c.getPackageName(), id(c, "layout", "widget_verse"));
        String[] vs = verse(c);
        JSONObject w;
        try { w = new JSONObject(prefs(c).getString("data", "{}")); } catch (Exception e) { w = new JSONObject(); }
        String ref = vs != null ? vs[0] : "";
        String text = vs != null ? vs[1] : "Open Upshifts Bible once, and today\u2019s verse will appear here every day.";
        v.setTextViewText(id(c, "id", "wv_text"), vs != null ? "\u201C" + text + "\u201D" : text);
        v.setTextViewText(id(c, "id", "wv_ref"), ref);
        v.setViewVisibility(id(c, "id", "wv_ref"), ref.isEmpty() ? View.GONE : View.VISIBLE);
        // the reading line: today's plan reading first, else where they stopped reading
        String plan = w.optString("plan"), planRef = w.optString("planRef"), cont = w.optString("cont");
        String label, go;
        if (!plan.isEmpty()) { label = plan; go = planRef.isEmpty() ? cont : planRef; }
        else if (!cont.isEmpty()) { label = "Continue reading \u00B7 " + cont; go = cont; }
        else { label = "Open the Bible"; go = ""; }
        int streak = w.optInt("streak", 0);
        boolean tall = minHeightDp >= 150 || minHeightDp == 0;
        v.setTextViewText(id(c, "id", "wv_read"), label);
        v.setViewVisibility(id(c, "id", "wv_readrow"), tall ? View.VISIBLE : View.GONE);
        v.setTextViewText(id(c, "id", "wv_streak"), streak > 0 ? streak + (streak == 1 ? " day" : " days") : "");
        v.setViewVisibility(id(c, "id", "wv_streak"), streak > 0 ? View.VISIBLE : View.GONE);
        v.setInt(id(c, "id", "wv_text"), "setMaxLines", minHeightDp == 0 ? 6 : minHeightDp < 110 ? 2 : minHeightDp < 150 ? 4 : minHeightDp < 220 ? 5 : 9);
        // the word of the day: one Hebrew or Greek word, a new one each day
        String[] wd = word(w);
        boolean showWord = wd != null && (minHeightDp >= 180 || minHeightDp == 0);
        v.setViewVisibility(id(c, "id", "wv_wordrow"), showWord ? View.VISIBLE : View.GONE);
        if (showWord) {
            v.setTextViewText(id(c, "id", "wv_word"), wd[0]);
            v.setTextViewText(id(c, "id", "wv_wordm"), wd[1] + " \u00B7 \u201C" + wd[2] + "\u201D");
            v.setOnClickPendingIntent(id(c, "id", "wv_wordrow"), open(c, 44, "word:" + wd[3]));
            v.setInt(id(c, "id", "wv_text"), "setMaxLines", minHeightDp == 0 ? 4 : minHeightDp < 220 ? 3 : 7);
        }
        v.setOnClickPendingIntent(id(c, "id", "wv_card"), open(c, 41, ref));
        v.setOnClickPendingIntent(id(c, "id", "wv_readrow"), open(c, 42, go));
        return v;
    }

    /** today's word of the day from the list the app hands over: {original, transliteration, meaning, strongs} */
    static String[] word(JSONObject w) {
        try {
            JSONArray a = w.optJSONArray("words"); if (a == null) return null;
            String d = today();
            for (int i = 0; i < a.length(); i++) {
                JSONObject o = a.getJSONObject(i);
                if (d.equals(o.optString("d"))) return new String[]{o.optString("o"), o.optString("t"), o.optString("m"), o.optString("s")};
            }
        } catch (Exception e) { }
        return null;
    }

    static void updateAll(Context c) {
        try {
            AppWidgetManager m = AppWidgetManager.getInstance(c);
            int[] ids = m.getAppWidgetIds(new ComponentName(c, VerseWidget.class));
            for (int i : ids) m.updateAppWidget(i, build(c, height(m, i)));
            if (ids.length > 0) scheduleMidnight(c);
        } catch (Exception e) { }
    }

    static int height(AppWidgetManager m, int i) {
        try { Bundle o = m.getAppWidgetOptions(i); return o == null ? 0 : o.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 0); } catch (Exception e) { return 0; }
    }

    static void scheduleMidnight(Context c) {
        AlarmManager am = (AlarmManager) c.getSystemService(Context.ALARM_SERVICE);
        if (am == null) return;
        Calendar k = Calendar.getInstance();
        k.add(Calendar.DAY_OF_YEAR, 1);
        k.set(Calendar.HOUR_OF_DAY, 0); k.set(Calendar.MINUTE, 1); k.set(Calendar.SECOND, 0);
        PendingIntent p = PendingIntent.getBroadcast(c, 43, new Intent(c, VerseWidget.class).setAction(TICK), PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        am.setWindow(AlarmManager.RTC, k.getTimeInMillis(), 15 * 60 * 1000L, p);
    }

    @Override public void onUpdate(Context c, AppWidgetManager m, int[] ids) {
        for (int i : ids) m.updateAppWidget(i, build(c, height(m, i)));
        scheduleMidnight(c);
    }

    @Override public void onAppWidgetOptionsChanged(Context c, AppWidgetManager m, int i, Bundle o) {
        m.updateAppWidget(i, build(c, o == null ? 0 : o.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 0)));
    }

    @Override public void onReceive(Context c, Intent in) {
        String a = in.getAction();
        if (TICK.equals(a) || Intent.ACTION_MY_PACKAGE_REPLACED.equals(a) || Intent.ACTION_BOOT_COMPLETED.equals(a)) { updateAll(c); return; }
        super.onReceive(c, in);
    }
}
