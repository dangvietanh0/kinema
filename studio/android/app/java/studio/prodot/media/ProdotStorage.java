package studio.prodot.media;

import android.Manifest;
import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Context;
import android.content.pm.PackageManager;
import android.media.MediaScannerConnection;
import android.net.Uri;
import android.os.Build;
import android.os.Environment;
import android.provider.MediaStore;

import org.json.JSONObject;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.lang.reflect.Method;

/**
 * Shared Android storage publisher for Prodot Studio.
 *
 * <p>Stages files from app-private storage into Android shared storage under
 * {@code Prodot Studio/rendered} using MediaStore on API 29+ (so Gallery and
 * Files expose exported PNGs, GIFs, MP4s, ZIPs, and 3D scenes immediately) and
 * public Documents with MediaScannerConnection on API 28 and below.</p>
 */
public final class ProdotStorage {
    private static final String DEFAULT_SUBDIR = "Prodot Studio/rendered";

    private ProdotStorage() {
    }

    /**
     * True only on Android 9 (API 28) and older when the legacy shared-storage
     * write permission has not been granted yet. API 29+ publishes through
     * MediaStore and never needs it.
     */
    public static boolean needsLegacyWritePermission() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            return false;
        }
        Context context = resolveApplicationContext();
        if (context == null) {
            return false;
        }
        return context.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE)
                != PackageManager.PERMISSION_GRANTED;
    }

    public static String publishMedia(String sourcePath, String relativeSubdir, String mimeType, String displayName) {
        JSONObject out = new JSONObject();
        try {
            if (sourcePath == null || sourcePath.isEmpty()) {
                return errorJson("Source path is empty.");
            }
            File src = new File(sourcePath);
            if (!src.isFile() || !src.canRead()) {
                return errorJson("Source file is missing or unreadable: " + sourcePath);
            }
            Context context = resolveApplicationContext();
            if (context == null) {
                return errorJson("Android application context is unavailable.");
            }
            String subdir = (relativeSubdir == null || relativeSubdir.trim().isEmpty())
                    ? DEFAULT_SUBDIR
                    : relativeSubdir.trim();
            String name = (displayName == null || displayName.trim().isEmpty())
                    ? src.getName()
                    : displayName.trim();
            String mime = (mimeType == null || mimeType.trim().isEmpty())
                    ? "application/octet-stream"
                    : mimeType.trim();

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                String[] routed = routeMediaStore(mime, subdir);
                Uri collection = Uri.parse(routed[0]);
                String relPath = routed[1];
                ContentResolver resolver = context.getContentResolver();
                ContentValues values = new ContentValues();
                values.put(MediaStore.MediaColumns.DISPLAY_NAME, name);
                values.put(MediaStore.MediaColumns.MIME_TYPE, mime);
                values.put(MediaStore.MediaColumns.RELATIVE_PATH, relPath);
                values.put(MediaStore.MediaColumns.IS_PENDING, 1);

                Uri itemUri = resolver.insert(collection, values);
                if (itemUri == null) {
                    return errorJson("MediaStore insert failed for " + name);
                }
                try (InputStream in = new FileInputStream(src);
                     OutputStream outStream = resolver.openOutputStream(itemUri)) {
                    if (outStream == null) {
                        resolver.delete(itemUri, null, null);
                        return errorJson("Could not open MediaStore output stream.");
                    }
                    copyStream(in, outStream);
                } catch (Throwable copyErr) {
                    resolver.delete(itemUri, null, null);
                    throw copyErr;
                }
                ContentValues done = new ContentValues();
                done.put(MediaStore.MediaColumns.IS_PENDING, 0);
                resolver.update(itemUri, done, null, null);

                out.put("ok", true);
                out.put("published", true);
                out.put("uri", itemUri.toString());
                out.put("publicPath", relPath + "/" + name);
                return out.toString();
            }

            if (needsLegacyWritePermission()) {
                JSONObject denied = new JSONObject();
                denied.put("ok", false);
                denied.put("published", false);
                denied.put("needsPermission", true);
                denied.put("error", "Storage permission is needed to save into the shared Documents folder.");
                return denied.toString();
            }
            File docs = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS);
            File targetDir = new File(docs, subdir);
            if (!targetDir.exists() && !targetDir.mkdirs()) {
                return errorJson("Could not create shared directory: " + targetDir.getAbsolutePath());
            }
            File dst = new File(targetDir, name);
            try (InputStream in = new FileInputStream(src);
                 OutputStream outStream = new FileOutputStream(dst)) {
                copyStream(in, outStream);
            }
            MediaScannerConnection.scanFile(context, new String[]{dst.getAbsolutePath()}, new String[]{mime}, null);
            out.put("ok", true);
            out.put("published", true);
            out.put("uri", dst.toURI().toString());
            out.put("publicPath", dst.getAbsolutePath());
            return out.toString();
        } catch (Throwable error) {
            String msg = error.getMessage();
            return errorJson(msg == null || msg.isEmpty() ? error.getClass().getSimpleName() : msg);
        }
    }

    private static String[] routeMediaStore(String mime, String subdir) {
        if (mime.startsWith("image/")) {
            return new String[]{
                    MediaStore.Images.Media.EXTERNAL_CONTENT_URI.toString(),
                    Environment.DIRECTORY_PICTURES + "/" + subdir
            };
        }
        if (mime.startsWith("video/")) {
            return new String[]{
                    MediaStore.Video.Media.EXTERNAL_CONTENT_URI.toString(),
                    Environment.DIRECTORY_MOVIES + "/" + subdir
            };
        }
        return new String[]{
                MediaStore.Files.getContentUri("external").toString(),
                Environment.DIRECTORY_DOCUMENTS + "/" + subdir
        };
    }

    private static void copyStream(InputStream in, OutputStream out) throws Exception {
        byte[] buffer = new byte[65536];
        int read;
        while ((read = in.read(buffer)) != -1) {
            out.write(buffer, 0, read);
        }
        out.flush();
    }

    /**
     * Shared-storage access state as JSON: {"sdk", "allFiles" (Android 11+
     * All files access, or the legacy grants on Android 10 and older),
     * "read", "write", "root"}. With allFiles the app reads and writes
     * ordinary paths under /storage/emulated/0 directly.
     */
    public static String storageStatus() {
        JSONObject out = new JSONObject();
        try {
            int sdk = Build.VERSION.SDK_INT;
            Context context = resolveApplicationContext();
            boolean read = false;
            boolean write = false;
            boolean all = false;
            if (sdk >= Build.VERSION_CODES.R) {
                all = Environment.isExternalStorageManager();
                read = all;
                write = all;
            } else if (context != null) {
                read = context.checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE)
                        == PackageManager.PERMISSION_GRANTED;
                write = context.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE)
                        == PackageManager.PERMISSION_GRANTED;
                all = read && write;
            }
            out.put("ok", true);
            out.put("sdk", sdk);
            out.put("allFiles", all);
            out.put("read", read);
            out.put("write", write);
            out.put("root", Environment.getExternalStorageDirectory().getAbsolutePath());
        } catch (Throwable error) {
            try {
                out.put("ok", false);
                out.put("error", String.valueOf(error.getMessage()));
            } catch (Exception ignored) {
            }
        }
        return out.toString();
    }

    /**
     * Tells the media scanner about a file written straight into shared
     * storage, so Gallery and Files list it at once.
     */
    public static boolean scanFile(String path, String mimeType) {
        try {
            Context context = resolveApplicationContext();
            if (context == null || path == null || path.isEmpty()) {
                return false;
            }
            String[] mimes = (mimeType == null || mimeType.isEmpty()) ? null : new String[] {mimeType};
            MediaScannerConnection.scanFile(context, new String[] {path}, mimes, null);
            return true;
        } catch (Throwable ignored) {
            return false;
        }
    }

    private static Context resolveApplicationContext() {
        try {
            Class<?> at = Class.forName("android.app.ActivityThread");
            Method current = at.getMethod("currentApplication");
            Object app = current.invoke(null);
            if (app instanceof Context) {
                return ((Context) app).getApplicationContext();
            }
        } catch (Throwable ignored) {
        }
        return null;
    }

    private static String errorJson(String message) {
        JSONObject obj = new JSONObject();
        try {
            obj.put("ok", false);
            obj.put("published", false);
            obj.put("error", message == null ? "Storage error" : message);
        } catch (Exception ignored) {
        }
        return obj.toString();
    }
}
