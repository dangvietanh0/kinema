package studio.prodot.media;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.media.AudioFormat;
import android.media.Image;
import android.media.MediaCodec;
import android.media.MediaCodecInfo;
import android.media.MediaCodecList;
import android.media.MediaExtractor;
import android.media.MediaFormat;
import android.media.MediaMuxer;
import android.media.MediaMetadataRetriever;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.File;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.ShortBuffer;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Real H.264 + AAC MP4 encoder for Prodot Studio.
 *
 * <p>One encode runs at a time. GDScript calls {@link #encode(String, String)}
 * and polls {@link #progress()}, {@link #done()}, {@link #error()} and
 * {@link #cancel()}. The encoder reads numbered frames (PNG, or raw RGBA8
 * streamed from the renderer while it is still rendering), converts them to
 * I420 on several cores, encodes with MediaCodec, decodes and mixes the manifest audio to
 * 44.1 kHz stereo, encodes AAC and muxes both tracks with MediaMuxer.</p>
 *
 * <p>This class is compiled into the Android app module by
 * scripts/stage-android.sh. It is never loaded on desktop.</p>
 */
public final class ProdotVideoEncoder {
    private static final String TAG = "ProdotVideoEncoder";
    private static final int AUDIO_SAMPLE_RATE = 44100;
    private static final int AUDIO_CHANNELS = 2;
    private static final long DEQUEUE_TIMEOUT_US = 10000L;
    private static final AtomicBoolean RUNNING = new AtomicBoolean(false);
    private static final int CONVERT_THREADS = Math.max(1, Math.min(4, Runtime.getRuntime().availableProcessors() - 1));
    private static final java.util.concurrent.ExecutorService CONVERT_POOL =
            java.util.concurrent.Executors.newFixedThreadPool(CONVERT_THREADS, runnable -> {
                Thread thread = new Thread(runnable, "ProdotYuv");
                thread.setDaemon(true);
                return thread;
            });

    private static volatile int sProgress = 0;
    private static volatile boolean sDone = false;
    private static volatile String sError = "";
    private static volatile boolean sCancelled = false;

    private ProdotVideoEncoder() {
    }

    public static void encode(String manifestJson, String outputPath) {
        if (!RUNNING.compareAndSet(false, true)) {
            return;
        }
        sProgress = 0;
        sDone = false;
        sError = "";
        sCancelled = false;
        Thread thread = new Thread(() -> {
            try {
                runEncode(manifestJson, outputPath);
                if (sCancelled) {
                    sError = "Encode cancelled.";
                } else {
                    sProgress = 100;
                }
            } catch (CancelledException cancelled) {
                sCancelled = true;
                sError = "Encode cancelled.";
                deleteQuietly(outputPath);
            } catch (Throwable error) {
                String msg = error.getMessage();
                sError = (msg == null || msg.trim().isEmpty())
                        ? error.getClass().getSimpleName()
                        : msg;
                deleteQuietly(outputPath);
            } finally {
                RUNNING.set(false);
                sDone = true;
            }
        }, "ProdotVideoEncoder");
        thread.start();
    }

    public static int progress() {
        return sProgress;
    }

    public static boolean done() {
        return sDone;
    }

    public static String error() {
        return sError == null ? "" : sError;
    }

    public static void cancel() {
        sCancelled = true;
    }

    public static String capabilities() {
        JSONObject out = new JSONObject();
        try {
            JSONArray profiles = new JSONArray();
            JSONArray levels = new JSONArray();
            int maxWidth = 0;
            int maxHeight = 0;
            boolean highProfile = false;
            boolean vbr = false;
            MediaCodecList list = new MediaCodecList(MediaCodecList.REGULAR_CODECS);
            for (MediaCodecInfo info : list.getCodecInfos()) {
                if (info.isEncoder()) {
                    for (String type : info.getSupportedTypes()) {
                        if (!type.equalsIgnoreCase(MediaFormat.MIMETYPE_VIDEO_AVC)) {
                            continue;
                        }
                        MediaCodecInfo.CodecCapabilities caps = info.getCapabilitiesForType(type);
                        MediaCodecInfo.VideoCapabilities video = caps.getVideoCapabilities();
                        if (video != null) {
                            maxWidth = Math.max(maxWidth, video.getSupportedWidths().getUpper());
                            maxHeight = Math.max(maxHeight, video.getSupportedHeights().getUpper());
                        }
                        if (supportsVbr(caps)) {
                            vbr = true;
                        }
                        for (MediaCodecInfo.CodecProfileLevel level : caps.profileLevels) {
                            profiles.put(level.profile);
                            levels.put(level.level);
                            if (level.profile == MediaCodecInfo.CodecProfileLevel.AVCProfileHigh) {
                                highProfile = true;
                            }
                        }
                    }
                }
            }
            JSONArray aac = new JSONArray();
            java.util.LinkedHashSet<Integer> aacRates = new java.util.LinkedHashSet<>();
            for (MediaCodecInfo info : list.getCodecInfos()) {
                if (!info.isEncoder()) {
                    continue;
                }
                for (String type : info.getSupportedTypes()) {
                    if (!type.equalsIgnoreCase(MediaFormat.MIMETYPE_AUDIO_AAC)) {
                        continue;
                    }
                    MediaCodecInfo.CodecCapabilities audioCaps = info.getCapabilitiesForType(type);
                    MediaCodecInfo.AudioCapabilities audio = audioCaps.getAudioCapabilities();
                    if (audio != null) {
                        for (int rate : audio.getSupportedSampleRates()) {
                            aacRates.add(rate);
                        }
                    }
                }
            }
            for (int rate : aacRates) {
                aac.put(rate);
            }
            out.put("supported", true);
            out.put("avc", "video/avc");
            out.put("profiles", profiles);
            out.put("levels", levels);
            out.put("max_width", maxWidth);
            out.put("max_height", maxHeight);
            out.put("aac", aac);
            out.put("supports_4k", maxWidth >= 3840 && maxHeight >= 2160);
            out.put("supports_1440p", maxWidth >= 2560 && maxHeight >= 1440);
            out.put("supports_high_profile", highProfile);
            out.put("supports_vbr", vbr);
            out.put("streaming_raw", true);
        } catch (Throwable error) {
            out = new JSONObject();
            try {
                out.put("supported", false);
                out.put("error", error.getMessage());
                out.put("supports_4k", false);
                out.put("supports_1440p", false);
                out.put("supports_high_profile", false);
                out.put("supports_vbr", false);
            } catch (Exception ignored) {
            }
        }
        return out.toString();
    }

    public static String probe(String path) {
        JSONObject out = new JSONObject();
        MediaExtractor extractor = new MediaExtractor();
        MediaMetadataRetriever retriever = new MediaMetadataRetriever();
        try {
            extractor.setDataSource(path);
            boolean video = false;
            boolean audio = false;
            int width = 0;
            int height = 0;
            String videoMime = "";
            String audioMime = "";
            long durationUs = 0L;
            for (int index = 0; index < extractor.getTrackCount(); index++) {
                MediaFormat format = extractor.getTrackFormat(index);
                String mime = format.getString(MediaFormat.KEY_MIME);
                if (mime == null) {
                    continue;
                }
                if (mime.startsWith("video/")) {
                    video = true;
                    videoMime = mime;
                    width = format.containsKey(MediaFormat.KEY_WIDTH) ? format.getInteger(MediaFormat.KEY_WIDTH) : width;
                    height = format.containsKey(MediaFormat.KEY_HEIGHT) ? format.getInteger(MediaFormat.KEY_HEIGHT) : height;
                } else if (mime.startsWith("audio/")) {
                    audio = true;
                    audioMime = mime;
                }
                if (format.containsKey(MediaFormat.KEY_DURATION)) {
                    durationUs = Math.max(durationUs, format.getLong(MediaFormat.KEY_DURATION));
                }
            }
            retriever.setDataSource(path);
            String durationMs = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION);
            if (durationMs != null) {
                durationUs = Math.max(durationUs, Long.parseLong(durationMs) * 1000L);
            }
            out.put("duration", durationUs / 1000000.0);
            out.put("width", width);
            out.put("height", height);
            out.put("video", video);
            out.put("audio", audio);
            out.put("videoMime", videoMime);
            out.put("audioMime", audioMime);
            out.put("size", new File(path).length());
        } catch (Throwable error) {
            try {
                out.put("error", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
            } catch (Exception ignored) {
            }
        } finally {
            try {
                extractor.release();
            } catch (Exception ignored) {
            }
            try {
                retriever.release();
            } catch (Exception ignored) {
            }
        }
        return out.toString();
    }

    // ---------------------------------------------------------------------
    // Encode pipeline
    // ---------------------------------------------------------------------

    /** True while a worker thread owns the encoder. GDScript checks this
     *  before starting so a second export never silently becomes a no-op. */
    public static boolean isRunning() {
        return RUNNING.get();
    }

    private static void runEncode(String manifestJson, String outputPath) throws Exception {
        JSONObject manifest = new JSONObject(manifestJson);
        int width = Math.max(2, manifest.getInt("width") & ~1);
        int height = Math.max(2, manifest.getInt("height") & ~1);
        int fps = Math.max(1, manifest.getInt("fps"));
        double rangeStart = manifest.optDouble("start", 0.0);
        int bitrate = manifest.getInt("bitrate");
        int audioBitrate = Math.max(8000, manifest.optInt("audioBitrate", 192000));
        String frameDir = manifest.getString("frameDir");
        String pattern = manifest.getString("framePattern");
        int frameCount = manifest.getInt("frameCount");
        // "rgba": tightly packed RGBA8 frames of width x height, no header.
        // "streaming": frames appear while the encoder runs (renamed into
        // place when complete) and each one is deleted once it is encoded.
        boolean rawFrames = "rgba".equals(manifest.optString("frameFormat", "png"));
        boolean streaming = manifest.optBoolean("streaming", false);
        long frameWaitMs = (long) (Math.max(1.0, manifest.optDouble("frameWaitSeconds", 600.0)) * 1000.0);
        JSONArray audioEntries = manifest.optJSONArray("audio");
        File directory = new File(frameDir);
        if (!directory.isDirectory()) {
            throw new IllegalStateException("Frame directory does not exist: " + frameDir);
        }
        if (frameCount <= 0) {
            throw new IllegalStateException("There are no frames to encode.");
        }
        File output = new File(outputPath);
        File parent = output.getParentFile();
        if (parent != null && !parent.exists() && !parent.mkdirs()) {
            throw new IllegalStateException("Could not create the output folder.");
        }
        deleteQuietly(outputPath);

        // Audio is mixed and encoded first: it is small, and its output format
        // must be known before the muxer starts. Video is then streamed into
        // the muxer frame by frame, so memory use no longer grows with the
        // length or bitrate of the render.
        EncodedAudio audio = null;
        if (audioEntries != null && audioEntries.length() > 0) {
            int audioSampleRate = selectAudioSampleRate();
            short[] mixed = mixAudio(audioEntries, frameCount, fps, rangeStart, audioSampleRate);
            if (mixed.length > 0) {
                audio = encodeAudio(mixed, audioBitrate, audioSampleRate);
                if (audio.samples.isEmpty()) {
                    audio = null;
                } else {
                    normalizeSampleTimestamps(audio.samples);
                }
            }
        }
        sProgress = 10;

        MuxerSink sink = new MuxerSink(outputPath, audio);
        try {
            FrameSource source = new FrameSource(directory, pattern, rawFrames, streaming, frameWaitMs);
            encodeVideo(source, frameCount, width, height, fps, bitrate, sink);
            if (sCancelled) {
                throw new CancelledException();
            }
            sink.finish();
        } finally {
            sink.release();
        }
        if (!output.exists() || output.length() <= 0) {
            throw new IllegalStateException("The MP4 file is empty.");
        }
    }

    /**
     * Owns the MediaMuxer. The video track is added when the encoder reports
     * its output format; encoded video is written straight from the codec
     * buffer, and the pre-encoded audio is interleaved by presentation time.
     */
    private static final class MuxerSink {
        private final MediaMuxer muxer;
        private final EncodedAudio audio;
        private final MediaCodec.BufferInfo scratch = new MediaCodec.BufferInfo();
        private int videoTrack = -1;
        private int audioTrack = -1;
        private int audioCursor = 0;
        private long lastVideoPts = -1L;
        private int videoSamples = 0;
        private boolean started = false;
        private boolean stopped = false;

        MuxerSink(String path, EncodedAudio audio) throws Exception {
            this.muxer = new MediaMuxer(path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4);
            this.audio = audio;
        }

        boolean started() {
            return started;
        }

        void start(MediaFormat videoFormat) {
            if (started) {
                // MediaMuxer cannot add tracks after start(); a late format
                // change from the codec keeps the first, already-muxed format.
                return;
            }
            videoTrack = muxer.addTrack(videoFormat);
            if (audio != null && audio.format != null) {
                audioTrack = muxer.addTrack(audio.format);
            }
            muxer.start();
            started = true;
        }

        void writeVideo(ByteBuffer data, MediaCodec.BufferInfo info) {
            if (!started) {
                throw new IllegalStateException("The video encoder produced data before its output format.");
            }
            long pts = Math.max(0L, info.presentationTimeUs);
            if (lastVideoPts >= 0L && pts <= lastVideoPts) {
                pts = lastVideoPts + 1L;
            }
            lastVideoPts = pts;
            writeAudioUpTo(pts);
            scratch.set(info.offset, info.size, pts, info.flags & ~MediaCodec.BUFFER_FLAG_END_OF_STREAM);
            muxer.writeSampleData(videoTrack, data, scratch);
            videoSamples++;
        }

        private void writeAudioUpTo(long ptsUs) {
            if (audioTrack < 0 || audio == null) {
                return;
            }
            while (audioCursor < audio.samples.size()) {
                Sample sample = audio.samples.get(audioCursor);
                if (sample.info.presentationTimeUs > ptsUs) {
                    break;
                }
                muxer.writeSampleData(audioTrack, ByteBuffer.wrap(sample.data), sample.info);
                audioCursor++;
            }
        }

        void finish() {
            if (!started || videoSamples == 0) {
                throw new IllegalStateException("The video encoder produced no frames.");
            }
            writeAudioUpTo(Long.MAX_VALUE);
            muxer.stop();
            stopped = true;
        }

        void release() {
            if (started && !stopped) {
                try {
                    muxer.stop();
                } catch (Exception ignored) {
                }
            }
            try {
                muxer.release();
            } catch (Exception ignored) {
            }
        }
    }

    private static void resetQuietly(MediaCodec codec) {
        try {
            codec.reset();
        } catch (Exception ignored) {
        }
    }

    /**
     * Where numbered frames come from: PNG files decoded with BitmapFactory,
     * or raw RGBA8 files read straight into the colour converter. In streaming
     * mode the renderer is still producing frames, so a missing frame is
     * waited for (the renderer renames each one into place only when it is
     * complete) and every frame is deleted as soon as it has been converted,
     * which keeps disk use to a handful of frames.
     */
    private static final class FrameSource {
        final File directory;
        final String pattern;
        final boolean raw;
        final boolean streaming;
        final long waitMs;
        byte[] rawBuffer;

        FrameSource(File directory, String pattern, boolean raw, boolean streaming, long waitMs) {
            this.directory = directory;
            this.pattern = pattern;
            this.raw = raw;
            this.streaming = streaming;
            this.waitMs = waitMs;
        }

        File frameFile(int index) {
            return new File(directory, String.format(java.util.Locale.ROOT, pattern, index + 1));
        }

        File await(int index) throws Exception {
            File file = frameFile(index);
            if (!streaming) {
                return file;
            }
            long deadline = System.currentTimeMillis() + waitMs;
            while (!file.exists()) {
                if (sCancelled) {
                    throw new CancelledException();
                }
                if (System.currentTimeMillis() > deadline) {
                    throw new IllegalStateException("Frame " + (index + 1) + " was not rendered in time.");
                }
                Thread.sleep(4L);
            }
            return file;
        }

        void consumed(File file) {
            if (streaming && !file.delete()) {
                file.deleteOnExit();
            }
        }

        byte[] readRaw(File file, int expected) throws Exception {
            if (rawBuffer == null || rawBuffer.length != expected) {
                rawBuffer = new byte[expected];
            }
            long length = file.length();
            if (length != expected) {
                throw new IllegalStateException("Frame " + file.getName() + " has " + length
                        + " bytes, expected " + expected + ".");
            }
            try (java.io.FileInputStream in = new java.io.FileInputStream(file)) {
                int offset = 0;
                while (offset < expected) {
                    int read = in.read(rawBuffer, offset, expected - offset);
                    if (read < 0) {
                        throw new IllegalStateException("Frame " + file.getName() + " ended early.");
                    }
                    offset += read;
                }
            }
            return rawBuffer;
        }
    }

    private static void encodeVideo(FrameSource source, int frameCount,
                                    int width, int height, int fps, int bitrate,
                                    MuxerSink sink) throws Exception {
        MediaCodecInfo codecInfo = findVideoEncoder(width, height);
        MediaCodecInfo.CodecCapabilities caps = codecInfo == null
                ? null
                : codecInfo.getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC);
        int colorFormat = caps == null
                ? MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible
                : selectColorFormat(caps);
        boolean vbr = caps != null && supportsVbr(caps);
        MediaFormat format = buildVideoFormat(width, height, fps, bitrate, colorFormat, vbr);
        int[] profileLevel = caps == null ? null : selectProfileLevel(caps, width, height, fps);
        boolean profileKeysSet = profileLevel != null;
        if (profileKeysSet) {
            format.setInteger(MediaFormat.KEY_PROFILE, profileLevel[0]);
            format.setInteger(MediaFormat.KEY_LEVEL, profileLevel[1]);
        }
        MediaCodec encoder = codecInfo == null
                ? MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
                : MediaCodec.createByCodecName(codecInfo.getName());
        try {
            encoder.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE);
        } catch (Exception rejected) {
            // Some encoders advertise a profile/level they then reject at
            // configure time. Do the retry once, and only once, without those
            // two keys; every other format key stays exactly as requested. A
            // failed configure can leave the codec in the error state, so it is
            // reset before every retry.
            resetQuietly(encoder);
            try {
                MediaFormat fallback = buildVideoFormat(width, height, fps, bitrate, colorFormat, vbr);
                encoder.configure(fallback, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE);
            } catch (Exception secondReject) {
                resetQuietly(encoder);
                try {
                    MediaFormat safeFallback = buildVideoFormat(width, height, fps, bitrate, colorFormat, false);
                    encoder.configure(safeFallback, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE);
                } catch (Exception thirdReject) {
                    encoder.release();
                    encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC);
                    colorFormat = MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible;
                    MediaFormat generic = buildVideoFormat(width, height, fps, bitrate, colorFormat, false);
                    encoder.configure(generic, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE);
                }
            }
        }
        encoder.start();
        YuvFrame yuv = new YuvFrame(width, height);
        byte[] packed = new byte[width * height * 3 / 2];
        BitmapFactory.Options decodeOptions = new BitmapFactory.Options();
        decodeOptions.inPreferredConfig = Bitmap.Config.ARGB_8888;
        try {
            for (int index = 0; index < frameCount; index++) {
                if (sCancelled) {
                    throw new CancelledException();
                }
                File frameFile = source.await(index);
                if (source.raw) {
                    yuv.loadRgba(source.readRaw(frameFile, width * height * 4));
                } else {
                    Bitmap bitmap = BitmapFactory.decodeFile(frameFile.getAbsolutePath(), decodeOptions);
                    if (bitmap == null) {
                        throw new IllegalStateException("Could not decode frame: " + frameFile.getName());
                    }
                    if (bitmap.getWidth() != width || bitmap.getHeight() != height) {
                        Bitmap scaled = Bitmap.createScaledBitmap(bitmap, width, height, true);
                        if (scaled != bitmap) {
                            bitmap.recycle();
                            bitmap = scaled;
                        }
                    }
                    yuv.load(bitmap);
                    bitmap.recycle();
                }
                source.consumed(frameFile);
                int inputIndex = dequeueInputWithDrain(encoder, null, null, sink);
                if (inputIndex < 0) {
                    throw new IllegalStateException("The video encoder timed out waiting for an input buffer.");
                }
                long ptsUs = (long) index * 1000000L / fps;
                // The codec's own Image describes the real plane strides and
                // slice height for every YUV420 layout, so prefer it; tightly
                // packed buffers skew on encoders with aligned strides.
                Image inputImg = null;
                try {
                    inputImg = encoder.getInputImage(inputIndex);
                } catch (Exception ignored) {
                    inputImg = null;
                }
                if (inputImg != null) {
                    fillImageYUV420(yuv, inputImg);
                    encoder.queueInputBuffer(inputIndex, 0, packed.length, ptsUs, 0);
                } else {
                    if (colorFormat == MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420SemiPlanar) {
                        fillNV12(yuv, packed);
                    } else {
                        fillI420(yuv, packed);
                    }
                    ByteBuffer input = encoder.getInputBuffer(inputIndex);
                    if (input == null || input.capacity() < packed.length) {
                        throw new IllegalStateException("The video encoder input buffer is too small.");
                    }
                    input.clear();
                    input.put(packed);
                    encoder.queueInputBuffer(inputIndex, 0, packed.length, ptsUs, 0);
                }
                drainEncoder(encoder, null, false, sink);
                sProgress = Math.min(98, 10 + (int) (88.0 * (index + 1) / Math.max(1, frameCount)));
            }
            int inputIndex = dequeueInputWithDrain(encoder, null, null, sink);
            if (inputIndex >= 0) {
                encoder.queueInputBuffer(inputIndex, 0, 0, (long) frameCount * 1000000L / fps,
                        MediaCodec.BUFFER_FLAG_END_OF_STREAM);
            }
            drainEncoder(encoder, null, true, sink);
        } finally {
            try {
                encoder.stop();
            } catch (Exception ignored) {
            }
            encoder.release();
        }
        if (!sink.started()) {
            throw new IllegalStateException("The video encoder never reported an output format.");
        }
    }

    /**
     * Drains encoded output. With a sink (video) the codec buffer is written
     * straight into the muxer; without one (audio) the payload is copied into
     * {@code samples}. Returns the latest output format change, if any.
     */
    private static MediaFormat drainEncoder(MediaCodec encoder, List<Sample> samples, boolean endOfStream,
                                            MuxerSink sink) {
        MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
        MediaFormat changed = null;
        int idle = 0;
        while (true) {
            int index = encoder.dequeueOutputBuffer(info, DEQUEUE_TIMEOUT_US);
            if (index == MediaCodec.INFO_TRY_AGAIN_LATER) {
                if (!endOfStream) {
                    break;
                }
                if (++idle > 300) {
                    break;
                }
                continue;
            }
            idle = 0;
            if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                changed = encoder.getOutputFormat();
                if (sink != null) {
                    sink.start(changed);
                }
                continue;
            }
            if (index < 0) {
                continue;
            }
            ByteBuffer buffer = encoder.getOutputBuffer(index);
            if (buffer != null && info.size > 0 && (info.flags & MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0) {
                buffer.position(info.offset);
                buffer.limit(info.offset + info.size);
                if (sink != null) {
                    sink.writeVideo(buffer, info);
                } else if (samples != null) {
                    byte[] data = new byte[info.size];
                    buffer.get(data);
                    samples.add(new Sample(data, info));
                }
            }
            encoder.releaseOutputBuffer(index, false);
            if ((info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                break;
            }
        }
        return changed;
    }

    private static int dequeueInputWithDrain(MediaCodec encoder, List<Sample> samples, MediaFormat[] formatHolder,
                                             MuxerSink sink) throws Exception {
        for (int attempt = 0; attempt < 500; attempt++) {
            if (sCancelled) {
                throw new CancelledException();
            }
            int inputIndex = encoder.dequeueInputBuffer(DEQUEUE_TIMEOUT_US);
            if (inputIndex >= 0) {
                return inputIndex;
            }
            MediaFormat changed = drainEncoder(encoder, samples, false, sink);
            if (changed != null && formatHolder != null && formatHolder.length > 0) {
                formatHolder[0] = changed;
            }
        }
        return -1;
    }

    private static MediaCodecInfo findVideoEncoder(int width, int height) {
        MediaCodecList list = new MediaCodecList(MediaCodecList.REGULAR_CODECS);
        MediaCodecInfo fallback = null;
        for (MediaCodecInfo info : list.getCodecInfos()) {
            if (!info.isEncoder()) {
                continue;
            }
            for (String type : info.getSupportedTypes()) {
                if (!type.equalsIgnoreCase(MediaFormat.MIMETYPE_VIDEO_AVC)) {
                    continue;
                }
                MediaCodecInfo.CodecCapabilities caps = info.getCapabilitiesForType(type);
                MediaCodecInfo.VideoCapabilities video = caps.getVideoCapabilities();
                if (video != null && !video.isSizeSupported(width, height)) {
                    continue;
                }
                for (int fmt : caps.colorFormats) {
                    if (fmt == MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420SemiPlanar
                            || fmt == MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Planar
                            || fmt == MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible) {
                        return info;
                    }
                }
                if (fallback == null) {
                    fallback = info;
                }
            }
        }
        return fallback;
    }

    private static int selectColorFormat(MediaCodecInfo.CodecCapabilities caps) {
        // Flexible YUV guarantees getInputImage(), which carries the codec's
        // real strides. Packed SemiPlanar (NV12) / Planar (I420) are fallbacks.
        for (int candidate : caps.colorFormats) {
            if (candidate == MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible) {
                return candidate;
            }
        }
        for (int candidate : caps.colorFormats) {
            if (candidate == MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420SemiPlanar) {
                return candidate;
            }
        }
        for (int candidate : caps.colorFormats) {
            if (candidate == MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Planar) {
                return candidate;
            }
        }
        return MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible;
    }

    /** The real encoder format. Profile/level are added separately so the
     *  one-retry fallback can rebuild this without them. */
    private static MediaFormat buildVideoFormat(int width, int height, int fps, int bitrate,
                                                int colorFormat, boolean vbr) {
        MediaFormat format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height);
        format.setInteger(MediaFormat.KEY_COLOR_FORMAT, colorFormat);
        format.setInteger(MediaFormat.KEY_BIT_RATE, bitrate);
        format.setInteger(MediaFormat.KEY_FRAME_RATE, fps);
        format.setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1);
        // Frames are converted with BT.709 limited-range coefficients; tag the
        // stream so players do not decode it with BT.601 and shift colours.
        format.setInteger(MediaFormat.KEY_COLOR_STANDARD, MediaFormat.COLOR_STANDARD_BT709);
        format.setInteger(MediaFormat.KEY_COLOR_RANGE, MediaFormat.COLOR_RANGE_LIMITED);
        format.setInteger(MediaFormat.KEY_COLOR_TRANSFER, MediaFormat.COLOR_TRANSFER_SDR_VIDEO);
        if (android.os.Build.VERSION.SDK_INT >= 29) {
            // Presentation order must equal decode order for the muxer path.
            format.setInteger(MediaFormat.KEY_MAX_B_FRAMES, 0);
        }
        if (vbr) {
            format.setInteger(MediaFormat.KEY_BITRATE_MODE,
                    MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_VBR);
        }
        return format;
    }

    /** VBR is only requested when this encoder advertises the mode. */
    private static boolean supportsVbr(MediaCodecInfo.CodecCapabilities caps) {
        MediaCodecInfo.EncoderCapabilities encoderCaps = caps.getEncoderCapabilities();
        return encoderCaps != null && encoderCaps.isBitrateModeSupported(
                MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_VBR);
    }

    /** Prefer High, then Main, then Baseline, but only a profile the codec
     *  actually advertises. Returns {profile, level} or null. */
    private static int[] selectProfileLevel(MediaCodecInfo.CodecCapabilities caps,
                                            int width, int height, int fps) {
        int profile = 0;
        if (hasProfile(caps, MediaCodecInfo.CodecProfileLevel.AVCProfileHigh)) {
            profile = MediaCodecInfo.CodecProfileLevel.AVCProfileHigh;
        } else if (hasProfile(caps, MediaCodecInfo.CodecProfileLevel.AVCProfileMain)) {
            profile = MediaCodecInfo.CodecProfileLevel.AVCProfileMain;
        } else if (hasProfile(caps, MediaCodecInfo.CodecProfileLevel.AVCProfileBaseline)) {
            profile = MediaCodecInfo.CodecProfileLevel.AVCProfileBaseline;
        }
        if (profile == 0) {
            return null;
        }
        int level = selectLevel(caps, profile, width, height, fps);
        if (level == 0) {
            return null;
        }
        return new int[]{profile, level};
    }

    private static boolean hasProfile(MediaCodecInfo.CodecCapabilities caps, int profile) {
        for (MediaCodecInfo.CodecProfileLevel level : caps.profileLevels) {
            if (level.profile == profile) {
                return true;
            }
        }
        return false;
    }

    /** Smallest advertised level that covers the frame size and frame rate.
     *  When none covers the target, use the highest advertised level and let
     *  the configure retry drop the keys. Never invent an unadvertised level. */
    private static int selectLevel(MediaCodecInfo.CodecCapabilities caps, int profile,
                                   int width, int height, int fps) {
        int best = 0;
        int highest = 0;
        for (MediaCodecInfo.CodecProfileLevel entry : caps.profileLevels) {
            if (entry.profile != profile) {
                continue;
            }
            if (highest == 0 || entry.level > highest) {
                highest = entry.level;
            }
            if (levelCovers(entry.level, width, height, fps)
                    && (best == 0 || entry.level < best)) {
                best = entry.level;
            }
        }
        return best != 0 ? best : highest;
    }

    /** H.264 level limits: {max frame size in macroblocks, max macroblocks/s}. */
    private static long[] levelCapacity(int level) {
        switch (level) {
            case MediaCodecInfo.CodecProfileLevel.AVCLevel1:
            case MediaCodecInfo.CodecProfileLevel.AVCLevel1b:
                return new long[]{99L, 1485L};
            case MediaCodecInfo.CodecProfileLevel.AVCLevel11:
                return new long[]{396L, 3000L};
            case MediaCodecInfo.CodecProfileLevel.AVCLevel12:
                return new long[]{396L, 6000L};
            case MediaCodecInfo.CodecProfileLevel.AVCLevel13:
            case MediaCodecInfo.CodecProfileLevel.AVCLevel2:
                return new long[]{396L, 11880L};
            case MediaCodecInfo.CodecProfileLevel.AVCLevel21:
                return new long[]{792L, 19800L};
            case MediaCodecInfo.CodecProfileLevel.AVCLevel22:
            case MediaCodecInfo.CodecProfileLevel.AVCLevel3:
                return new long[]{1620L, 40500L};
            case MediaCodecInfo.CodecProfileLevel.AVCLevel31:
                return new long[]{3600L, 108000L};
            case MediaCodecInfo.CodecProfileLevel.AVCLevel32:
                return new long[]{5120L, 216000L};
            case MediaCodecInfo.CodecProfileLevel.AVCLevel4:
            case MediaCodecInfo.CodecProfileLevel.AVCLevel41:
                return new long[]{8192L, 245760L};
            case MediaCodecInfo.CodecProfileLevel.AVCLevel42:
                return new long[]{8704L, 522240L};
            case MediaCodecInfo.CodecProfileLevel.AVCLevel5:
                return new long[]{22080L, 589824L};
            case MediaCodecInfo.CodecProfileLevel.AVCLevel51:
                return new long[]{36864L, 983040L};
            case MediaCodecInfo.CodecProfileLevel.AVCLevel52:
                return new long[]{36864L, 2073600L};
            default:
                return null;
        }
    }

    private static boolean levelCovers(int level, int width, int height, int fps) {
        long[] capacity = levelCapacity(level);
        if (capacity == null) {
            return false;
        }
        long macroblockWidth = (width + 15) / 16;
        long macroblockHeight = (height + 15) / 16;
        long frameSize = macroblockWidth * macroblockHeight;
        long frameRate = frameSize * fps;
        return frameSize <= capacity[0] && frameRate <= capacity[1];
    }

    /**
     * One RGB frame converted to 8-bit YUV 4:2:0 planes with BT.709
     * limited-range coefficients. Chroma is the average of each 2x2 block, not
     * a single sample, so edges do not alias. Buffers are reused per frame.
     */
    private static final class YuvFrame {
        final int width;
        final int height;
        final int chromaWidth;
        final int chromaHeight;
        final int[] argb;
        final byte[] y;
        final byte[] u;
        final byte[] v;

        YuvFrame(int width, int height) {
            this.width = width;
            this.height = height;
            this.chromaWidth = width / 2;
            this.chromaHeight = height / 2;
            this.argb = new int[width * height];
            this.y = new byte[width * height];
            this.u = new byte[chromaWidth * chromaHeight];
            this.v = new byte[chromaWidth * chromaHeight];
        }

        void load(Bitmap bitmap) {
            bitmap.getPixels(argb, 0, width, 0, 0, width, height);
            parallelRows(cy -> convertArgbRow(cy));
        }

        /** Raw RGBA8 bytes (as Godot writes them) straight to YUV. */
        void loadRgba(byte[] rgba) {
            parallelRows(cy -> convertRgbaRow(rgba, cy));
        }

        /**
         * Each chroma row owns two luma rows and one chroma row, so rows are
         * independent and the conversion splits across cores with no locking.
         */
        private void parallelRows(java.util.function.IntConsumer row) {
            int workers = Math.max(1, Math.min(CONVERT_THREADS, chromaHeight / 16));
            if (workers <= 1) {
                for (int cy = 0; cy < chromaHeight; cy++) {
                    row.accept(cy);
                }
                return;
            }
            java.util.List<java.util.concurrent.Future<?>> jobs = new java.util.ArrayList<>(workers);
            int band = (chromaHeight + workers - 1) / workers;
            for (int w = 0; w < workers; w++) {
                final int from = w * band;
                final int to = Math.min(chromaHeight, from + band);
                jobs.add(CONVERT_POOL.submit(() -> {
                    for (int cy = from; cy < to; cy++) {
                        row.accept(cy);
                    }
                }));
            }
            try {
                for (java.util.concurrent.Future<?> job : jobs) {
                    job.get();
                }
            } catch (Exception error) {
                throw new IllegalStateException("Colour conversion failed: " + error.getMessage(), error);
            }
        }

        private void convertArgbRow(int cy) {
            int row0 = (cy * 2) * width;
            int row1 = row0 + width;
            for (int x = 0; x < width; x++) {
                y[row0 + x] = luma(argb[row0 + x]);
                y[row1 + x] = luma(argb[row1 + x]);
            }
            for (int cx = 0; cx < chromaWidth; cx++) {
                int x0 = cx * 2;
                int c00 = argb[row0 + x0];
                int c01 = argb[row0 + x0 + 1];
                int c10 = argb[row1 + x0];
                int c11 = argb[row1 + x0 + 1];
                int r = (((c00 >> 16) & 0xFF) + ((c01 >> 16) & 0xFF) + ((c10 >> 16) & 0xFF) + ((c11 >> 16) & 0xFF) + 2) >> 2;
                int g = (((c00 >> 8) & 0xFF) + ((c01 >> 8) & 0xFF) + ((c10 >> 8) & 0xFF) + ((c11 >> 8) & 0xFF) + 2) >> 2;
                int b = ((c00 & 0xFF) + (c01 & 0xFF) + (c10 & 0xFF) + (c11 & 0xFF) + 2) >> 2;
                chroma(cy * chromaWidth + cx, r, g, b);
            }
        }

        private void convertRgbaRow(byte[] rgba, int cy) {
            int row0 = (cy * 2) * width;
            int row1 = row0 + width;
            for (int x = 0; x < width; x++) {
                int p0 = (row0 + x) * 4;
                int p1 = (row1 + x) * 4;
                y[row0 + x] = luma(rgba[p0] & 0xFF, rgba[p0 + 1] & 0xFF, rgba[p0 + 2] & 0xFF);
                y[row1 + x] = luma(rgba[p1] & 0xFF, rgba[p1 + 1] & 0xFF, rgba[p1 + 2] & 0xFF);
            }
            for (int cx = 0; cx < chromaWidth; cx++) {
                int a = (row0 + cx * 2) * 4;
                int c = (row1 + cx * 2) * 4;
                int r = ((rgba[a] & 0xFF) + (rgba[a + 4] & 0xFF) + (rgba[c] & 0xFF) + (rgba[c + 4] & 0xFF) + 2) >> 2;
                int g = ((rgba[a + 1] & 0xFF) + (rgba[a + 5] & 0xFF) + (rgba[c + 1] & 0xFF) + (rgba[c + 5] & 0xFF) + 2) >> 2;
                int b = ((rgba[a + 2] & 0xFF) + (rgba[a + 6] & 0xFF) + (rgba[c + 2] & 0xFF) + (rgba[c + 6] & 0xFF) + 2) >> 2;
                chroma(cy * chromaWidth + cx, r, g, b);
            }
        }

        private static byte luma(int c) {
            return luma((c >> 16) & 0xFF, (c >> 8) & 0xFF, c & 0xFF);
        }

        private static byte luma(int r, int g, int b) {
            return (byte) clampByte(((47 * r + 157 * g + 16 * b + 128) >> 8) + 16);
        }

        private void chroma(int index, int r, int g, int b) {
            u[index] = (byte) clampByte(((-26 * r - 87 * g + 112 * b + 128) >> 8) + 128);
            v[index] = (byte) clampByte(((112 * r - 102 * g - 10 * b + 128) >> 8) + 128);
        }
    }

    private static void fillImageYUV420(YuvFrame frame, Image image) {
        Image.Plane[] planes = image.getPlanes();
        copyPlane(frame.y, frame.width, frame.height, planes[0]);
        copyPlane(frame.u, frame.chromaWidth, frame.chromaHeight, planes[1]);
        copyPlane(frame.v, frame.chromaWidth, frame.chromaHeight, planes[2]);
    }

    private static void copyPlane(byte[] src, int width, int height, Image.Plane plane) {
        ByteBuffer dst = plane.getBuffer();
        int rowStride = plane.getRowStride();
        int pixelStride = plane.getPixelStride();
        if (pixelStride == 1) {
            for (int row = 0; row < height; row++) {
                dst.position(row * rowStride);
                dst.put(src, row * width, width);
            }
            return;
        }
        for (int row = 0; row < height; row++) {
            int base = row * rowStride;
            int srcBase = row * width;
            for (int col = 0; col < width; col++) {
                dst.put(base + col * pixelStride, src[srcBase + col]);
            }
        }
    }

    /** Packed NV12 (SemiPlanar): Y plane, then interleaved U/V. */
    private static void fillNV12(YuvFrame frame, byte[] out) {
        int frameSize = frame.width * frame.height;
        System.arraycopy(frame.y, 0, out, 0, frameSize);
        int chroma = frame.u.length;
        for (int i = 0; i < chroma; i++) {
            out[frameSize + i * 2] = frame.u[i];
            out[frameSize + i * 2 + 1] = frame.v[i];
        }
    }

    /** Packed I420 (Planar): Y plane, U plane, V plane. */
    private static void fillI420(YuvFrame frame, byte[] out) {
        int frameSize = frame.width * frame.height;
        System.arraycopy(frame.y, 0, out, 0, frameSize);
        System.arraycopy(frame.u, 0, out, frameSize, frame.u.length);
        System.arraycopy(frame.v, 0, out, frameSize + frame.u.length, frame.v.length);
    }

    private static int selectAudioSampleRate() {
        try {
            MediaCodecList list = new MediaCodecList(MediaCodecList.REGULAR_CODECS);
            int fallbackRate = 0;
            for (MediaCodecInfo info : list.getCodecInfos()) {
                if (!info.isEncoder()) {
                    continue;
                }
                for (String type : info.getSupportedTypes()) {
                    if (!type.equalsIgnoreCase(MediaFormat.MIMETYPE_AUDIO_AAC)) {
                        continue;
                    }
                    MediaCodecInfo.CodecCapabilities caps = info.getCapabilitiesForType(type);
                    MediaCodecInfo.AudioCapabilities audio = caps.getAudioCapabilities();
                    if (audio == null) {
                        continue;
                    }
                    int[] rates = audio.getSupportedSampleRates();
                    if (rates == null) {
                        continue;
                    }
                    for (int rate : rates) {
                        if (rate == AUDIO_SAMPLE_RATE) {
                            return AUDIO_SAMPLE_RATE;
                        }
                        if (rate == 48000 || fallbackRate == 0) {
                            fallbackRate = rate;
                        }
                    }
                }
            }
            if (fallbackRate > 0) {
                return fallbackRate;
            }
        } catch (Throwable ignored) {
        }
        return AUDIO_SAMPLE_RATE;
    }

    private static short[] mixAudio(JSONArray entries, int frameCount, int fps, double rangeStart, int sampleRate) throws Exception {
        double duration = (double) frameCount / (double) fps;
        int totalFrames = Math.max(1, (int) Math.ceil(duration * sampleRate));
        short[] mix = new short[totalFrames * AUDIO_CHANNELS];
        for (int index = 0; index < entries.length(); index++) {
            JSONObject entry = entries.getJSONObject(index);
            String path = entry.getString("path");
            AudioPcm source = decodeAudio(path);
            if (source == null || source.samples.length == 0) {
                throw new IllegalStateException("Could not decode audio: " + path);
            }
            double start = entry.optDouble("start", 0.0);
            double trimStart = entry.optDouble("trimStart", 0.0);
            double trimEnd = entry.optDouble("trimEnd", 0.0);
            double volume = entry.optDouble("volume", 1.0);
            double fadeIn = entry.optDouble("fadeIn", 0.0);
            double fadeOut = entry.optDouble("fadeOut", 0.0);
            double trackDuration = trimEnd - trimStart;
            if (trackDuration <= 0.0) {
                continue;
            }
            int first = (int) Math.floor((start - rangeStart) * sampleRate);
            int last = Math.min(totalFrames, (int) Math.ceil((start + trackDuration - rangeStart) * sampleRate));
            for (int outFrame = Math.max(0, first); outFrame < last; outFrame++) {
                if (sCancelled) {
                    throw new CancelledException();
                }
                double sequenceTime = rangeStart + (double) outFrame / sampleRate;
                double envelope = fadeEnvelope(sequenceTime, start, trimStart, trimEnd, fadeIn, fadeOut);
                if (envelope <= 0.0) {
                    continue;
                }
                double sourceTime = trimStart + (sequenceTime - start);
                double sourcePos = sourceTime * source.sampleRate;
                int sourceFrame = (int) Math.floor(sourcePos);
                if (sourceFrame < 0 || sourceFrame >= source.frameCount()) {
                    continue;
                }
                double frac = sourcePos - sourceFrame;
                int nextFrame = Math.min(source.frameCount() - 1, sourceFrame + 1);
                double gain = volume * envelope;
                double left = source.sample(sourceFrame, 0) * (1.0 - frac) + source.sample(nextFrame, 0) * frac;
                double rightSample0 = source.channels > 1 ? source.sample(sourceFrame, 1) : source.sample(sourceFrame, 0);
                double rightSample1 = source.channels > 1 ? source.sample(nextFrame, 1) : source.sample(nextFrame, 0);
                double right = rightSample0 * (1.0 - frac) + rightSample1 * frac;
                int base = outFrame * AUDIO_CHANNELS;
                mix[base] = (short) clampPcm(Math.round(mix[base] + left * gain));
                mix[base + 1] = (short) clampPcm(Math.round(mix[base + 1] + right * gain));
            }
        }
        return mix;
    }

    private static double fadeEnvelope(double time, double start, double trimStart, double trimEnd,
                                       double fadeIn, double fadeOut) {
        double duration = trimEnd - trimStart;
        if (duration <= 0.0) {
            return 0.0;
        }
        double local = time - start;
        if (local < 0.0 || local > duration) {
            return 0.0;
        }
        double envelope = 1.0;
        double in = Math.min(fadeIn, duration);
        double out = Math.min(fadeOut, duration);
        if (in + out > duration) {
            double scale = duration / (in + out);
            in *= scale;
            out *= scale;
        }
        if (in > 0.0 && local < in) {
            envelope = Math.min(envelope, smoothstep(local / in));
        }
        if (out > 0.0 && local > duration - out) {
            envelope = Math.min(envelope, smoothstep((duration - local) / out));
        }
        return Math.max(0.0, Math.min(1.0, envelope));
    }

    private static double smoothstep(double value) {
        double t = Math.max(0.0, Math.min(1.0, value));
        return t * t * (3.0 - 2.0 * t);
    }

    private static AudioPcm decodeAudio(String path) throws Exception {
        MediaExtractor extractor = new MediaExtractor();
        MediaCodec decoder = null;
        try {
            extractor.setDataSource(path);
            int trackIndex = -1;
            MediaFormat format = null;
            for (int index = 0; index < extractor.getTrackCount(); index++) {
                MediaFormat candidate = extractor.getTrackFormat(index);
                String mime = candidate.getString(MediaFormat.KEY_MIME);
                if (mime != null && mime.startsWith("audio/")) {
                    trackIndex = index;
                    format = candidate;
                    break;
                }
            }
            if (trackIndex < 0 || format == null) {
                throw new IllegalStateException("No audio track in " + path);
            }
            extractor.selectTrack(trackIndex);
            String mime = format.getString(MediaFormat.KEY_MIME);
            int sampleRate = format.containsKey(MediaFormat.KEY_SAMPLE_RATE)
                    ? format.getInteger(MediaFormat.KEY_SAMPLE_RATE) : AUDIO_SAMPLE_RATE;
            int channels = format.containsKey(MediaFormat.KEY_CHANNEL_COUNT)
                    ? format.getInteger(MediaFormat.KEY_CHANNEL_COUNT) : 1;
            int pcmEncoding = format.containsKey(MediaFormat.KEY_PCM_ENCODING)
                    ? format.getInteger(MediaFormat.KEY_PCM_ENCODING) : AudioFormat.ENCODING_PCM_16BIT;

            List<short[]> chunks = new ArrayList<>();
            if ("audio/raw".equalsIgnoreCase(mime)) {
                ByteBuffer rawBuffer = ByteBuffer.allocateDirect(65536).order(ByteOrder.LITTLE_ENDIAN);
                while (true) {
                    if (sCancelled) {
                        throw new CancelledException();
                    }
                    rawBuffer.clear();
                    int size = extractor.readSampleData(rawBuffer, 0);
                    if (size < 0) {
                        break;
                    }
                    if (size > 0) {
                        rawBuffer.position(0);
                        rawBuffer.limit(size);
                        short[] chunk = pcmToShorts(rawBuffer, size, pcmEncoding);
                        if (chunk.length > 0) {
                            chunks.add(chunk);
                        }
                    }
                    extractor.advance();
                }
                if (chunks.isEmpty() && path.toLowerCase().endsWith(".wav")) {
                    return decodeWavDirect(path);
                }
            } else {
                decoder = MediaCodec.createDecoderByType(mime);
                decoder.configure(format, null, null, 0);
                decoder.start();
                MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
                boolean inputDone = false;
                boolean outputDone = false;
                int idle = 0;
                while (!outputDone) {
                    if (sCancelled) {
                        throw new CancelledException();
                    }
                    if (!inputDone) {
                        int inputIndex = decoder.dequeueInputBuffer(DEQUEUE_TIMEOUT_US);
                        if (inputIndex >= 0) {
                            ByteBuffer input = decoder.getInputBuffer(inputIndex);
                            int size = extractor.readSampleData(input, 0);
                            if (size < 0) {
                                decoder.queueInputBuffer(inputIndex, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM);
                                inputDone = true;
                            } else {
                                decoder.queueInputBuffer(inputIndex, 0, size, extractor.getSampleTime(), 0);
                                extractor.advance();
                            }
                        }
                    }
                    int outputIndex = decoder.dequeueOutputBuffer(info, DEQUEUE_TIMEOUT_US);
                    if (outputIndex == MediaCodec.INFO_TRY_AGAIN_LATER) {
                        if (inputDone && ++idle > 500) {
                            break;
                        }
                        continue;
                    }
                    idle = 0;
                    if (outputIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        MediaFormat outputFormat = decoder.getOutputFormat();
                        sampleRate = outputFormat.containsKey(MediaFormat.KEY_SAMPLE_RATE)
                                ? outputFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE) : sampleRate;
                        channels = outputFormat.containsKey(MediaFormat.KEY_CHANNEL_COUNT)
                                ? outputFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT) : channels;
                        pcmEncoding = outputFormat.containsKey(MediaFormat.KEY_PCM_ENCODING)
                                ? outputFormat.getInteger(MediaFormat.KEY_PCM_ENCODING) : pcmEncoding;
                    } else if (outputIndex >= 0) {
                        ByteBuffer output = decoder.getOutputBuffer(outputIndex);
                        if (output != null && info.size > 0
                                && (info.flags & MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0) {
                            output.position(info.offset);
                            output.limit(info.offset + info.size);
                            short[] chunk = pcmToShorts(output, info.size, pcmEncoding);
                            if (chunk.length > 0) {
                                chunks.add(chunk);
                            }
                        }
                        decoder.releaseOutputBuffer(outputIndex, false);
                        if ((info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                            outputDone = true;
                        }
                    }
                }
            }
            int total = 0;
            for (short[] chunk : chunks) {
                total += chunk.length;
            }
            short[] samples = new short[total];
            int offset = 0;
            for (short[] chunk : chunks) {
                System.arraycopy(chunk, 0, samples, offset, chunk.length);
                offset += chunk.length;
            }
            return new AudioPcm(samples, sampleRate, channels);
        } finally {
            if (decoder != null) {
                try {
                    decoder.stop();
                } catch (Exception ignored) {
                }
                try {
                    decoder.release();
                } catch (Exception ignored) {
                }
            }
            try {
                extractor.release();
            } catch (Exception ignored) {
            }
        }
    }

    private static short[] pcmToShorts(ByteBuffer buffer, int sizeBytes, int pcmEncoding) {
        ByteBuffer le = buffer.slice().order(ByteOrder.LITTLE_ENDIAN);
        if (pcmEncoding == AudioFormat.ENCODING_PCM_8BIT) {
            short[] out = new short[sizeBytes];
            for (int i = 0; i < sizeBytes; i++) {
                int u8 = le.get() & 0xFF;
                out[i] = (short) ((u8 - 128) << 8);
            }
            return out;
        }
        if (pcmEncoding == AudioFormat.ENCODING_PCM_FLOAT) {
            int count = sizeBytes / 4;
            short[] out = new short[count];
            for (int i = 0; i < count; i++) {
                float f = le.getFloat();
                out[i] = (short) clampPcm(Math.round(Math.max(-1.0f, Math.min(1.0f, f)) * 32767.0));
            }
            return out;
        }
        int count = sizeBytes / 2;
        short[] out = new short[count];
        le.asShortBuffer().get(out);
        return out;
    }

    private static AudioPcm decodeWavDirect(String path) throws Exception {
        byte[] bytes = java.nio.file.Files.readAllBytes(new File(path).toPath());
        if (bytes.length < 44) {
            return new AudioPcm(new short[0], AUDIO_SAMPLE_RATE, 1);
        }
        ByteBuffer buf = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN);
        int channels = 1;
        int sampleRate = AUDIO_SAMPLE_RATE;
        int bitsPerSample = 16;
        int audioFormat = 1;
        int pos = 12;
        while (pos + 8 <= bytes.length) {
            int chunkId = buf.getInt(pos);
            int chunkSize = buf.getInt(pos + 4);
            int dataPos = pos + 8;
            if (chunkId == 0x20746d66 && chunkSize >= 16 && dataPos + 16 <= bytes.length) { // "fmt "
                audioFormat = buf.getShort(dataPos) & 0xFFFF;
                channels = Math.max(1, buf.getShort(dataPos + 2) & 0xFFFF);
                sampleRate = Math.max(1, buf.getInt(dataPos + 4));
                bitsPerSample = buf.getShort(dataPos + 14) & 0xFFFF;
            } else if (chunkId == 0x61746164 && dataPos <= bytes.length) { // "data"
                int available = Math.min(Math.max(0, chunkSize), bytes.length - dataPos);
                ByteBuffer slice = ByteBuffer.wrap(bytes, dataPos, available).order(ByteOrder.LITTLE_ENDIAN);
                int encoding = AudioFormat.ENCODING_PCM_16BIT;
                if (bitsPerSample == 8) {
                    encoding = AudioFormat.ENCODING_PCM_8BIT;
                } else if (audioFormat == 3 && bitsPerSample == 32) {
                    encoding = AudioFormat.ENCODING_PCM_FLOAT;
                }
                return new AudioPcm(pcmToShorts(slice, available, encoding), sampleRate, channels);
            }
            pos = dataPos + Math.max(0, chunkSize) + (chunkSize & 1);
        }
        return new AudioPcm(new short[0], sampleRate, channels);
    }

    private static EncodedAudio encodeAudio(short[] pcm, int bitrate, int sampleRate) throws Exception {
        MediaFormat format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC,
                sampleRate, AUDIO_CHANNELS);
        format.setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC);
        format.setInteger(MediaFormat.KEY_BIT_RATE, bitrate);
        format.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16384);
        MediaCodec encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC);
        encoder.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE);
        encoder.start();
        List<Sample> samples = new ArrayList<>();
        MediaFormat[] outputFormatHolder = new MediaFormat[1];
        try {
            int totalFrames = pcm.length / AUDIO_CHANNELS;
            int frame = 0;
            while (frame < totalFrames) {
                if (sCancelled) {
                    throw new CancelledException();
                }
                int inputIndex = dequeueInputWithDrain(encoder, samples, outputFormatHolder, null);
                if (inputIndex < 0) {
                    throw new IllegalStateException("The audio encoder timed out waiting for an input buffer.");
                }
                ByteBuffer input = encoder.getInputBuffer(inputIndex);
                input.clear();
                int maxFrames = Math.min(1024, input.remaining() / (AUDIO_CHANNELS * 2));
                if (maxFrames <= 0) {
                    throw new IllegalStateException("The audio encoder input buffer is too small.");
                }
                int frames = Math.min(maxFrames, totalFrames - frame);
                ShortBuffer shorts = input.order(ByteOrder.nativeOrder()).asShortBuffer();
                shorts.put(pcm, frame * AUDIO_CHANNELS, frames * AUDIO_CHANNELS);
                long ptsUs = (long) frame * 1000000L / sampleRate;
                encoder.queueInputBuffer(inputIndex, 0, frames * AUDIO_CHANNELS * 2, ptsUs, 0);
                frame += frames;
                MediaFormat changed = drainEncoder(encoder, samples, false, null);
                if (changed != null) {
                    outputFormatHolder[0] = changed;
                }
                sProgress = Math.min(9, 2 + (int) (7.0 * frame / Math.max(1, totalFrames)));
            }
            int inputIndex = dequeueInputWithDrain(encoder, samples, outputFormatHolder, null);
            if (inputIndex >= 0) {
                encoder.queueInputBuffer(inputIndex, 0, 0, (long) frame * 1000000L / sampleRate,
                        MediaCodec.BUFFER_FLAG_END_OF_STREAM);
            }
            MediaFormat changed = drainEncoder(encoder, samples, true, null);
            if (changed != null) {
                outputFormatHolder[0] = changed;
            }
        } finally {
            try {
                encoder.stop();
            } catch (Exception ignored) {
            }
            encoder.release();
        }
        if (outputFormatHolder[0] == null) {
            throw new IllegalStateException("The audio encoder never reported an output format.");
        }
        for (Sample sample : samples) {
            sample.format = outputFormatHolder[0];
        }
        return new EncodedAudio(outputFormatHolder[0], samples);
    }

    private static void normalizeSampleTimestamps(List<Sample> samples) {
        long prevPts = -1L;
        for (Sample sample : samples) {
            long pts = Math.max(0L, sample.info.presentationTimeUs);
            if (prevPts >= 0L && pts <= prevPts) {
                pts = prevPts + 1L;
            }
            sample.info.presentationTimeUs = pts;
            prevPts = pts;
        }
    }

    private static int clampByte(double value) {
        return (int) Math.max(0, Math.min(255, Math.round(value)));
    }

    private static int clampPcm(long value) {
        return (int) Math.max(Short.MIN_VALUE, Math.min(Short.MAX_VALUE, value));
    }

    private static void deleteQuietly(String path) {
        try {
            File file = new File(path);
            if (file.exists()) {
                file.delete();
            }
        } catch (Exception ignored) {
        }
    }

    private static final class Sample {
        final byte[] data;
        final MediaCodec.BufferInfo info;
        MediaFormat format;
        int track;

        Sample(byte[] data, MediaCodec.BufferInfo info) {
            this.data = data;
            this.info = new MediaCodec.BufferInfo();
            // The payload was copied out of the codec buffer into a byte[] that
            // starts at index 0, so the muxer must not re-apply the codec offset
            // or receive EOS flags mid-mux.
            int cleanFlags = info.flags & ~MediaCodec.BUFFER_FLAG_END_OF_STREAM;
            this.info.set(0, info.size, info.presentationTimeUs, cleanFlags);
        }
    }

    private static final class EncodedAudio {
        final MediaFormat format;
        final List<Sample> samples;

        EncodedAudio(MediaFormat format, List<Sample> samples) {
            this.format = format;
            this.samples = samples;
        }
    }

    private static final class AudioPcm {
        final short[] samples;
        final int sampleRate;
        final int channels;

        AudioPcm(short[] samples, int sampleRate, int channels) {
            this.samples = samples;
            this.sampleRate = Math.max(1, sampleRate);
            this.channels = Math.max(1, channels);
        }

        int frameCount() {
            return samples.length / channels;
        }

        int sample(int frame, int channel) {
            int index = frame * channels + Math.min(channel, channels - 1);
            return index >= 0 && index < samples.length ? samples[index] : 0;
        }
    }

    private static final class CancelledException extends Exception {
        CancelledException() {
            super("Encode cancelled.");
        }
    }
}
