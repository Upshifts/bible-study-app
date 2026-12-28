package app.bible.study;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import java.io.File;
import java.io.FileNotFoundException;

/** Serves only cache/apk/UpshiftsBible.apk, read-only, to the app the person chose to send it with. */
public class ApkProvider extends ContentProvider {
    static final String AUTH = "app.bible.study.apk";
    static final String MIME = "application/vnd.android.package-archive";
    File file() throws FileNotFoundException {
        File f = new File(new File(getContext().getCacheDir(), "apk"), "UpshiftsBible.apk");
        if (!f.isFile()) throw new FileNotFoundException();
        return f;
    }
    boolean ok(Uri u) { return "UpshiftsBible.apk".equals(u.getLastPathSegment()); }
    @Override public boolean onCreate() { return true; }
    @Override public String getType(Uri u) { return MIME; }
    @Override public ParcelFileDescriptor openFile(Uri u, String mode) throws FileNotFoundException {
        if (!ok(u)) throw new FileNotFoundException();
        return ParcelFileDescriptor.open(file(), ParcelFileDescriptor.MODE_READ_ONLY);
    }
    @Override public Cursor query(Uri u, String[] p, String s, String[] a, String o) {
        try {
            if (!ok(u)) return null;
            File f = file();
            MatrixCursor c = new MatrixCursor(new String[]{"_display_name", "_size"});
            c.addRow(new Object[]{"UpshiftsBible.apk", f.length()});
            return c;
        } catch (FileNotFoundException e) { return null; }
    }
    @Override public Uri insert(Uri u, ContentValues v) { return null; }
    @Override public int delete(Uri u, String s, String[] a) { return 0; }
    @Override public int update(Uri u, ContentValues v, String s, String[] a) { return 0; }
}
