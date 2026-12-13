package studio.prodot.media;

import android.annotation.TargetApi;
import android.app.ActivityManager;
import android.app.ApplicationExitInfo;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.os.BatteryManager;
import android.os.Build;
import android.os.Debug;
import android.os.PowerManager;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;

/**
 * Post-mortem and device diagnostics for Prodot Studio.
 *
 * <p>Called from GDScript through JavaClassWrapper. Every method returns a
 * JSON string (or writes a file) and never throws: a failure is reported in
 * the JSON so diagnostics can never be the reason the app breaks.</p>
 *
 * <ul>
 *   <li>{@link #exitReasons}: why recent processes of this app ended
 *   (ActivityManager, API 30+), with each native crash's tombstone saved raw
 *   and decoded to text, and each ANR's traces saved.</li>
 *   <li>{@link #dumpLogcat} / {@link #dumpLogcatAsync}: this app's own logcat
 *   (an app may read the lines of its own uid, including those of a process
 *   that already died).</li>
 *   <li>{@link #deviceInfo} / {@link #quickState}: build, SoC, memory,
 *   thermal and battery state.</li>
 * </ul>
 */
public final class ProdotDiagnostics {
    private static final int MAX_TRACE_BYTES = 8 * 1024 * 1024;

    private ProdotDiagnostics() {
    }

    // ---------------------------------------------------------------------
    // Exit reasons
    // ---------------------------------------------------------------------

    /**
     * Recent exits of this package as {@code {"supported", "exits": [...]}}.
     * When {@code saveDir} is not empty, each exit's trace (tombstone or ANR
     * traces) is written there once, raw and decoded.
     */
    public static String exitReasons(String saveDir, int maxCount) {
        return exitReasons(saveDir, maxCount, 0);
    }

    /**
     * Like {@link #exitReasons(String, int)}, but saves traces only for the
     * process {@code tracePid} (0 saves every exit's trace).
     */
    public static String exitReasons(String saveDir, int maxCount, int tracePid) {
        JSONObject out = new JSONObject();
        try {
            if (Build.VERSION.SDK_INT < 30) {
                out.put("supported", false);
                out.put("error", "Exit reasons need Android 11 (API 30).");
                return out.toString();
            }
            out.put("supported", true);
            out.put("exits", collectExits(saveDir, maxCount <= 0 ? 16 : maxCount, tracePid));
        } catch (Throwable t) {
            putQuiet(out, "error", String.valueOf(t));
        }
        return out.toString();
    }

    @TargetApi(30)
    private static JSONArray collectExits(String saveDir, int maxCount, int tracePid) throws Exception {
        JSONArray exits = new JSONArray();
        Context context = resolveApplicationContext();
        if (context == null) {
            return exits;
        }
        ActivityManager am = (ActivityManager) context.getSystemService(Context.ACTIVITY_SERVICE);
        if (am == null) {
            return exits;
        }
        List<ApplicationExitInfo> list = am.getHistoricalProcessExitReasons(context.getPackageName(), 0, maxCount);
        File dir = (saveDir == null || saveDir.isEmpty()) ? null : new File(saveDir);
        for (ApplicationExitInfo info : list) {
            JSONObject e = new JSONObject();
            e.put("pid", info.getPid());
            e.put("process", info.getProcessName());
            e.put("reason", info.getReason());
            e.put("reason_name", reasonName(info.getReason()));
            e.put("status", info.getStatus());
            e.put("importance", info.getImportance());
            e.put("pss_kb", info.getPss());
            e.put("rss_kb", info.getRss());
            e.put("timestamp", info.getTimestamp());
            e.put("description", String.valueOf(info.getDescription()));
            if (dir != null && (tracePid <= 0 || tracePid == info.getPid())) {
                saveTrace(info, dir, e);
            }
            exits.put(e);
        }
        return exits;
    }

    @TargetApi(30)
    private static void saveTrace(ApplicationExitInfo info, File dir, JSONObject e) {
        boolean anr = info.getReason() == ApplicationExitInfo.REASON_ANR;
        boolean nativeCrash = info.getReason() == ApplicationExitInfo.REASON_CRASH_NATIVE;
        if (!anr && !nativeCrash) {
            return;
        }
        String stem = (anr ? "anr_" : "tombstone_") + info.getPid() + "_" + info.getTimestamp();
        File raw = new File(dir, stem + (anr ? ".txt" : ".pb"));
        try {
            if (!raw.exists()) {
                InputStream in = info.getTraceInputStream();
                if (in == null) {
                    e.put("trace", "none");
                    return;
                }
                byte[] data = readAll(in, MAX_TRACE_BYTES);
                in.close();
                if (!dir.exists()) {
                    dir.mkdirs();
                }
                writeFile(raw, data);
                if (nativeCrash) {
                    writeFile(new File(dir, stem + ".txt"), decodeTombstone(data).getBytes(StandardCharsets.UTF_8));
                }
            }
            e.put("trace", raw.getAbsolutePath());
            if (nativeCrash) {
                e.put("tombstone_text", new File(dir, stem + ".txt").getAbsolutePath());
            }
        } catch (Throwable t) {
            putQuiet(e, "trace_error", String.valueOf(t));
        }
    }

    private static String reasonName(int reason) {
        switch (reason) {
            case 1: return "EXIT_SELF";
            case 2: return "SIGNALED";
            case 3: return "LOW_MEMORY";
            case 4: return "CRASH";
            case 5: return "CRASH_NATIVE";
            case 6: return "ANR";
            case 7: return "INITIALIZATION_FAILURE";
            case 8: return "PERMISSION_CHANGE";
            case 9: return "EXCESSIVE_RESOURCE_USAGE";
            case 10: return "USER_REQUESTED";
            case 11: return "USER_STOPPED";
            case 12: return "DEPENDENCY_DIED";
            case 13: return "OTHER";
            case 14: return "FREEZER";
            case 15: return "PACKAGE_STATE_CHANGE";
            case 16: return "PACKAGE_UPDATED";
            default: return "UNKNOWN_" + reason;
        }
    }

    // ---------------------------------------------------------------------
    // Tombstone (protobuf, Android 12+) to text
    // ---------------------------------------------------------------------

    /** Minimal protobuf reader: enough to walk tombstone.proto. */
    private static final class Pb {
        final byte[] b;
        int pos;
        final int end;

        Pb(byte[] b, int start, int end) {
            this.b = b;
            this.pos = start;
            this.end = end;
        }

        boolean more() {
            return pos < end;
        }

        long varint() {
            long result = 0;
            int shift = 0;
            while (pos < end && shift < 64) {
                int v = b[pos++] & 0xff;
                result |= (long) (v & 0x7f) << shift;
                if ((v & 0x80) == 0) {
                    break;
                }
                shift += 7;
            }
            return result;
        }

        /** Length-delimited payload as a sub-reader. */
        Pb sub() {
            int len = (int) varint();
            int s = pos;
            int e = Math.min(end, s + Math.max(0, len));
            pos = e;
            return new Pb(b, s, e);
        }

        String str() {
            Pb p = sub();
            return new String(b, p.pos, p.end - p.pos, StandardCharsets.UTF_8);
        }

        void skip(int wire) {
            switch (wire) {
                case 0: varint(); break;
                case 1: pos = Math.min(end, pos + 8); break;
                case 2: sub(); break;
                case 5: pos = Math.min(end, pos + 4); break;
                default: pos = end; break;
            }
        }
    }

    private static final class Frame {
        long relPc;
        String function = "";
        long functionOffset;
        String file = "";
        String buildId = "";
    }

    private static final class ThreadInfo {
        int id;
        String name = "";
        List<Frame> frames = new ArrayList<>();
        List<String> notes = new ArrayList<>();
    }

    /** Render a tombstone protobuf as the classic text layout. */
    static String decodeTombstone(byte[] data) {
        StringBuilder sb = new StringBuilder();
        try {
            Pb p = new Pb(data, 0, data.length);
            String fingerprint = "";
            String timestamp = "";
            String abort = "";
            long pid = 0;
            long tid = 0;
            long uid = 0;
            long uptime = 0;
            List<String> cmd = new ArrayList<>();
            List<String> causes = new ArrayList<>();
            String signal = "";
            Map<Integer, ThreadInfo> threads = new TreeMap<>();
            List<String> logs = new ArrayList<>();
            while (p.more()) {
                long tag = p.varint();
                int field = (int) (tag >>> 3);
                int wire = (int) (tag & 7);
                if (wire == 2 && field == 2) {
                    fingerprint = p.str();
                } else if (wire == 2 && field == 4) {
                    timestamp = p.str();
                } else if (wire == 0 && field == 5) {
                    pid = p.varint();
                } else if (wire == 0 && field == 6) {
                    tid = p.varint();
                } else if (wire == 0 && field == 7) {
                    uid = p.varint();
                } else if (wire == 2 && field == 9) {
                    cmd.add(p.str());
                } else if (wire == 2 && field == 10) {
                    signal = decodeSignal(p.sub());
                } else if (wire == 2 && field == 14) {
                    abort = p.str();
                } else if (wire == 2 && field == 15) {
                    Pb c = p.sub();
                    while (c.more()) {
                        long t = c.varint();
                        if ((t >>> 3) == 1 && (t & 7) == 2) {
                            causes.add(c.str());
                        } else {
                            c.skip((int) (t & 7));
                        }
                    }
                } else if (wire == 2 && field == 16) {
                    ThreadInfo th = decodeThreadEntry(p.sub());
                    if (th != null) {
                        threads.put(th.id, th);
                    }
                } else if (wire == 2 && field == 18) {
                    decodeLogBuffer(p.sub(), logs);
                } else if (wire == 0 && field == 20) {
                    uptime = p.varint();
                } else {
                    p.skip(wire);
                }
            }
            sb.append("*** Tombstone decoded by Prodot Studio ***\n");
            sb.append("Build fingerprint: '").append(fingerprint).append("'\n");
            sb.append("Timestamp: ").append(timestamp).append('\n');
            sb.append("Process uptime: ").append(uptime).append("s\n");
            sb.append("Cmdline: ").append(String.join(" ", cmd)).append('\n');
            sb.append("pid: ").append(pid).append(", tid: ").append(tid).append(", uid: ").append(uid).append('\n');
            sb.append(signal).append('\n');
            if (!abort.isEmpty()) {
                sb.append("Abort message: '").append(abort).append("'\n");
            }
            for (String c : causes) {
                sb.append("Cause: ").append(c).append('\n');
            }
            ThreadInfo crashing = threads.get((int) tid);
            if (crashing != null) {
                sb.append("\nCrashing thread ").append(crashing.id).append(" (").append(crashing.name).append("):\n");
                appendFrames(sb, crashing, 64);
            }
            for (ThreadInfo th : threads.values()) {
                if (th == crashing) {
                    continue;
                }
                sb.append("\nThread ").append(th.id).append(" (").append(th.name).append("):\n");
                appendFrames(sb, th, 16);
            }
            if (!logs.isEmpty()) {
                sb.append("\nLast log lines of the process:\n");
                int from = Math.max(0, logs.size() - 400);
                for (int i = from; i < logs.size(); i++) {
                    sb.append(logs.get(i)).append('\n');
                }
            }
        } catch (Throwable t) {
            sb.append("\n[decode stopped: ").append(t).append("]\n");
        }
        return sb.toString();
    }

    private static String decodeSignal(Pb p) {
        long number = 0;
        long code = 0;
        String name = "";
        String codeName = "";
        boolean hasFault = false;
        long fault = 0;
        long senderPid = 0;
        while (p.more()) {
            long t = p.varint();
            int f = (int) (t >>> 3);
            int w = (int) (t & 7);
            if (f == 1 && w == 0) {
                number = p.varint();
            } else if (f == 2 && w == 2) {
                name = p.str();
            } else if (f == 3 && w == 0) {
                code = p.varint();
            } else if (f == 4 && w == 2) {
                codeName = p.str();
            } else if (f == 7 && w == 0) {
                senderPid = p.varint();
            } else if (f == 8 && w == 0) {
                hasFault = p.varint() != 0;
            } else if (f == 9 && w == 0) {
                fault = p.varint();
            } else {
                p.skip(w);
            }
        }
        return "signal " + (int) number + " (" + name + "), code " + (int) code + " (" + codeName + ")"
                + (hasFault ? ", fault addr 0x" + Long.toHexString(fault) : ", fault addr --------")
                + (senderPid != 0 ? ", from pid " + senderPid : "");
    }

    private static ThreadInfo decodeThreadEntry(Pb entry) {
        ThreadInfo th = null;
        while (entry.more()) {
            long t = entry.varint();
            if ((t >>> 3) == 2 && (t & 7) == 2) {
                th = decodeThread(entry.sub());
            } else {
                entry.skip((int) (t & 7));
            }
        }
        return th;
    }

    private static ThreadInfo decodeThread(Pb p) {
        ThreadInfo th = new ThreadInfo();
        while (p.more()) {
            long t = p.varint();
            int f = (int) (t >>> 3);
            int w = (int) (t & 7);
            if (f == 1 && w == 0) {
                th.id = (int) p.varint();
            } else if (f == 2 && w == 2) {
                th.name = p.str();
            } else if (f == 4 && w == 2) {
                th.frames.add(decodeFrame(p.sub()));
            } else if (f == 7 && w == 2) {
                th.notes.add(p.str());
            } else {
                p.skip(w);
            }
        }
        return th;
    }

    private static Frame decodeFrame(Pb p) {
        Frame fr = new Frame();
        while (p.more()) {
            long t = p.varint();
            int f = (int) (t >>> 3);
            int w = (int) (t & 7);
            if (f == 1 && w == 0) {
                fr.relPc = p.varint();
            } else if (f == 4 && w == 2) {
                fr.function = p.str();
            } else if (f == 5 && w == 0) {
                fr.functionOffset = p.varint();
            } else if (f == 6 && w == 2) {
                fr.file = p.str();
            } else if (f == 8 && w == 2) {
                fr.buildId = p.str();
            } else {
                p.skip(w);
            }
        }
        return fr;
    }

    private static void appendFrames(StringBuilder sb, ThreadInfo th, int limit) {
        for (String n : th.notes) {
            sb.append("  note: ").append(n).append('\n');
        }
        int i = 0;
        for (Frame fr : th.frames) {
            if (i >= limit) {
                sb.append("  ... ").append(th.frames.size() - limit).append(" more frames\n");
                break;
            }
            sb.append(String.format("  #%02d pc %016x  %s", i, fr.relPc, fr.file));
            if (!fr.function.isEmpty()) {
                sb.append(" (").append(fr.function).append('+').append(fr.functionOffset).append(')');
            }
            if (!fr.buildId.isEmpty()) {
                sb.append(" (BuildId: ").append(fr.buildId).append(')');
            }
            sb.append('\n');
            i++;
        }
    }

    private static void decodeLogBuffer(Pb p, List<String> out) {
        String buffer = "";
        while (p.more()) {
            long t = p.varint();
            int f = (int) (t >>> 3);
            int w = (int) (t & 7);
            if (f == 1 && w == 2) {
                buffer = p.str();
            } else if (f == 2 && w == 2) {
                Pb m = p.sub();
                String ts = "";
                long mpid = 0;
                long mtid = 0;
                long prio = 0;
                String tag = "";
                String msg = "";
                while (m.more()) {
                    long mt = m.varint();
                    int mf = (int) (mt >>> 3);
                    int mw = (int) (mt & 7);
                    if (mf == 1 && mw == 2) {
                        ts = m.str();
                    } else if (mf == 2 && mw == 0) {
                        mpid = m.varint();
                    } else if (mf == 3 && mw == 0) {
                        mtid = m.varint();
                    } else if (mf == 4 && mw == 0) {
                        prio = m.varint();
                    } else if (mf == 5 && mw == 2) {
                        tag = m.str();
                    } else if (mf == 6 && mw == 2) {
                        msg = m.str();
                    } else {
                        m.skip(mw);
                    }
                }
                String levels = "??VDIWEFS";
                String level = prio >= 0 && prio < levels.length() ? String.valueOf(levels.charAt((int) prio)) : "?";
                out.add(ts + " " + mpid + " " + mtid + " " + level + " " + tag + ": " + msg + "  [" + buffer + "]");
            } else {
                p.skip(w);
            }
        }
    }

    // ---------------------------------------------------------------------
    // Logcat
    // ---------------------------------------------------------------------

    /**
     * Write this app's logcat (main, system and crash buffers) to
     * {@code outPath}, keeping the newest {@code maxBytes}. Returns JSON.
     */
    public static String dumpLogcat(String outPath, int maxBytes) {
        JSONObject out = new JSONObject();
        try {
            byte[] data = runLogcat(new String[]{"logcat", "-d", "-v", "threadtime", "-b", "main,system,crash"}, maxBytes);
            if (data.length < 64) {
                data = runLogcat(new String[]{"logcat", "-d", "-v", "threadtime"}, maxBytes);
            }
            writeFile(new File(outPath), data);
            out.put("ok", true);
            out.put("bytes", data.length);
            out.put("path", outPath);
        } catch (Throwable t) {
            putQuiet(out, "ok", false);
            putQuiet(out, "error", String.valueOf(t));
        }
        return out.toString();
    }

    /** Same as {@link #dumpLogcat} on a background thread; touches doneMarker when finished. */
    public static boolean dumpLogcatAsync(final String outPath, final int maxBytes, final String doneMarker) {
        try {
            Thread worker = new Thread(new Runnable() {
                @Override
                public void run() {
                    String result = dumpLogcat(outPath, maxBytes);
                    try {
                        if (doneMarker != null && !doneMarker.isEmpty()) {
                            writeFile(new File(doneMarker), result.getBytes(StandardCharsets.UTF_8));
                        }
                    } catch (Throwable ignored) {
                    }
                }
            }, "ProdotLogcatDump");
            worker.setDaemon(true);
            worker.start();
            return true;
        } catch (Throwable t) {
            return false;
        }
    }

    private static byte[] runLogcat(String[] command, int maxBytes) throws Exception {
        int cap = maxBytes <= 0 ? 4 * 1024 * 1024 : maxBytes;
        Process process = new ProcessBuilder(command).redirectErrorStream(true).start();
        InputStream in = process.getInputStream();
        ArrayDeque<byte[]> chunks = new ArrayDeque<>();
        long total = 0;
        byte[] buffer = new byte[65536];
        int read;
        while ((read = in.read(buffer)) != -1) {
            byte[] chunk = new byte[read];
            System.arraycopy(buffer, 0, chunk, 0, read);
            chunks.addLast(chunk);
            total += read;
            while (total > cap && chunks.size() > 1) {
                total -= chunks.removeFirst().length;
            }
        }
        in.close();
        process.waitFor();
        ByteArrayOutputStream outBytes = new ByteArrayOutputStream((int) Math.min(total, Integer.MAX_VALUE));
        for (byte[] chunk : chunks) {
            outBytes.write(chunk);
        }
        return outBytes.toByteArray();
    }

    // ---------------------------------------------------------------------
    // Device state
    // ---------------------------------------------------------------------

    /** Static facts about the device and this install. */
    public static String deviceInfo() {
        JSONObject out = new JSONObject();
        try {
            out.put("manufacturer", Build.MANUFACTURER);
            out.put("brand", Build.BRAND);
            out.put("model", Build.MODEL);
            out.put("device", Build.DEVICE);
            out.put("product", Build.PRODUCT);
            out.put("hardware", Build.HARDWARE);
            out.put("board", Build.BOARD);
            out.put("fingerprint", Build.FINGERPRINT);
            out.put("release", Build.VERSION.RELEASE);
            out.put("sdk", Build.VERSION.SDK_INT);
            out.put("security_patch", Build.VERSION.SECURITY_PATCH);
            JSONArray abis = new JSONArray();
            for (String abi : Build.SUPPORTED_ABIS) {
                abis.put(abi);
            }
            out.put("abis", abis);
            if (Build.VERSION.SDK_INT >= 31) {
                putSoc(out);
            }
            out.put("java_max_heap_mb", Runtime.getRuntime().maxMemory() / (1024 * 1024));
            Context context = resolveApplicationContext();
            if (context != null) {
                ActivityManager am = (ActivityManager) context.getSystemService(Context.ACTIVITY_SERVICE);
                if (am != null) {
                    ActivityManager.MemoryInfo mi = new ActivityManager.MemoryInfo();
                    am.getMemoryInfo(mi);
                    out.put("ram_total_mb", mi.totalMem / (1024 * 1024));
                    out.put("ram_available_mb", mi.availMem / (1024 * 1024));
                    out.put("ram_threshold_mb", mi.threshold / (1024 * 1024));
                    out.put("low_ram_device", am.isLowRamDevice());
                    out.put("memory_class_mb", am.getMemoryClass());
                    out.put("large_memory_class_mb", am.getLargeMemoryClass());
                }
                PackageManager pm = context.getPackageManager();
                PackageInfo pi = pm.getPackageInfo(context.getPackageName(), 0);
                out.put("package", context.getPackageName());
                out.put("version_name", pi.versionName);
                out.put("version_code", Build.VERSION.SDK_INT >= 28 ? pi.getLongVersionCode() : pi.versionCode);
                out.put("first_install", pi.firstInstallTime);
                out.put("last_update", pi.lastUpdateTime);
                out.put("target_sdk", context.getApplicationInfo().targetSdkVersion);
                out.put("vulkan_hardware_level", featureVersion(pm, PackageManager.FEATURE_VULKAN_HARDWARE_LEVEL));
                out.put("vulkan_hardware_version", featureVersion(pm, PackageManager.FEATURE_VULKAN_HARDWARE_VERSION));
                out.put("vulkan_deqp_level", featureVersion(pm, "android.software.vulkan.deqp.level"));
            }
            out.put("gpu_driver_property", systemProperty("ro.gfx.driver.0"));
            out.put("egl_property", systemProperty("ro.hardware.egl"));
            out.put("vulkan_property", systemProperty("ro.hardware.vulkan"));
            out.put("state", new JSONObject(quickState()));
        } catch (Throwable t) {
            putQuiet(out, "error", String.valueOf(t));
        }
        return out.toString();
    }

    @TargetApi(31)
    private static void putSoc(JSONObject out) throws Exception {
        out.put("soc_manufacturer", Build.SOC_MANUFACTURER);
        out.put("soc_model", Build.SOC_MODEL);
    }

    /** Cheap, changing state: memory pressure, thermal and battery. */
    public static String quickState() {
        JSONObject out = new JSONObject();
        try {
            Context context = resolveApplicationContext();
            out.put("native_heap_mb", Debug.getNativeHeapAllocatedSize() / (1024.0 * 1024.0));
            if (context == null) {
                return out.toString();
            }
            ActivityManager am = (ActivityManager) context.getSystemService(Context.ACTIVITY_SERVICE);
            if (am != null) {
                ActivityManager.MemoryInfo mi = new ActivityManager.MemoryInfo();
                am.getMemoryInfo(mi);
                out.put("ram_available_mb", mi.availMem / (1024 * 1024));
                out.put("low_memory", mi.lowMemory);
            }
            PowerManager power = (PowerManager) context.getSystemService(Context.POWER_SERVICE);
            if (power != null) {
                out.put("power_save", power.isPowerSaveMode());
                if (Build.VERSION.SDK_INT >= 29) {
                    putThermal(out, power);
                }
            }
            Intent battery = context.registerReceiver(null, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
            if (battery != null) {
                out.put("battery_temp_c", battery.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 0) / 10.0);
                int level = battery.getIntExtra(BatteryManager.EXTRA_LEVEL, -1);
                int scale = battery.getIntExtra(BatteryManager.EXTRA_SCALE, -1);
                if (level >= 0 && scale > 0) {
                    out.put("battery_pct", Math.round(level * 100.0f / scale));
                }
                out.put("charging", battery.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) != 0);
            }
        } catch (Throwable t) {
            putQuiet(out, "error", String.valueOf(t));
        }
        return out.toString();
    }

    @TargetApi(29)
    private static void putThermal(JSONObject out, PowerManager power) throws Exception {
        int status = power.getCurrentThermalStatus();
        out.put("thermal_status", status);
        String[] names = {"none", "light", "moderate", "severe", "critical", "emergency", "shutdown"};
        out.put("thermal", status >= 0 && status < names.length ? names[status] : String.valueOf(status));
        if (Build.VERSION.SDK_INT >= 30) {
            float headroom = power.getThermalHeadroom(10);
            if (!Float.isNaN(headroom)) {
                out.put("thermal_headroom_10s", headroom);
            }
        }
    }

    // ---------------------------------------------------------------------
    // Helpers
    // ---------------------------------------------------------------------

    private static int featureVersion(PackageManager pm, String feature) {
        try {
            if (Build.VERSION.SDK_INT >= 24) {
                android.content.pm.FeatureInfo[] features = pm.getSystemAvailableFeatures();
                if (features != null) {
                    for (android.content.pm.FeatureInfo info : features) {
                        if (feature.equals(info.name)) {
                            return info.version;
                        }
                    }
                }
            }
        } catch (Throwable ignored) {
        }
        return -1;
    }

    private static String systemProperty(String key) {
        try {
            Class<?> sp = Class.forName("android.os.SystemProperties");
            Method get = sp.getMethod("get", String.class);
            Object value = get.invoke(null, key);
            return value == null ? "" : value.toString();
        } catch (Throwable ignored) {
            return "";
        }
    }

    private static byte[] readAll(InputStream in, int cap) throws Exception {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buffer = new byte[65536];
        int read;
        while ((read = in.read(buffer)) != -1) {
            if (out.size() + read > cap) {
                out.write(buffer, 0, Math.max(0, cap - out.size()));
                break;
            }
            out.write(buffer, 0, read);
        }
        return out.toByteArray();
    }

    private static void writeFile(File file, byte[] data) throws Exception {
        File parent = file.getParentFile();
        if (parent != null && !parent.exists()) {
            parent.mkdirs();
        }
        File tmp = new File(file.getAbsolutePath() + ".tmp");
        OutputStream out = new FileOutputStream(tmp);
        try {
            out.write(data);
            out.flush();
        } finally {
            out.close();
        }
        if (!tmp.renameTo(file)) {
            file.delete();
            tmp.renameTo(file);
        }
    }

    private static void putQuiet(JSONObject obj, String key, Object value) {
        try {
            obj.put(key, value);
        } catch (Throwable ignored) {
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
}
