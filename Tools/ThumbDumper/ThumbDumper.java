import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Matrix;
import android.media.ExifInterface;
import android.media.ThumbnailUtils;
import android.os.Build;
import android.util.Size;
import java.io.BufferedReader;
import java.io.File;
import java.io.FileOutputStream;
import java.io.FileReader;

public class ThumbDumper {
    public static void main(String[] args) throws Exception {
        if (args.length < 2) {
            System.err.println("Usage: ThumbDumper <listFile> <outDir>");
            System.exit(1);
        }
        File listFile = new File(args[0]);
        File outDir = new File(args[1]);
        outDir.mkdirs();

        int count = 0;
        try (BufferedReader br = new BufferedReader(new FileReader(listFile))) {
            String path;
            while ((path = br.readLine()) != null) {
                path = path.trim();
                if (path.isEmpty()) continue;
                File src = new File(path);
                if (!src.exists() || !src.isFile()) continue;

                String name = src.getName();
                String outName = Integer.toHexString(path.hashCode()) + "_" + name + ".jpg";
                File outFile = new File(outDir, outName);
                if (outFile.exists() && outFile.length() > 0) continue;

                try {
                    Bitmap thumb = makeThumb(src);
                    if (thumb != null) {
                        try (FileOutputStream fos = new FileOutputStream(outFile)) {
                            thumb.compress(Bitmap.CompressFormat.JPEG, 78, fos);
                        }
                        thumb.recycle();
                        count++;
                    }
                } catch (Throwable ignored) {}
            }
        }
        System.out.println("THUMBS:" + count);
    }

    private static Bitmap makeThumb(File src) {
        String lower = src.getName().toLowerCase();
        boolean isVideo = lower.endsWith(".mp4") || lower.endsWith(".mov") || lower.endsWith(".mkv") || lower.endsWith(".webm") || lower.endsWith(".3gp");
        if (isVideo) {
            if (Build.VERSION.SDK_INT >= 29) {
                try {
                    return ThumbnailUtils.createVideoThumbnail(src, new Size(260, 260), null);
                } catch (Throwable ignored) {}
            }
            return null;
        }
        BitmapFactory.Options opts = new BitmapFactory.Options();
        opts.inJustDecodeBounds = true;
        BitmapFactory.decodeFile(src.getAbsolutePath(), opts);
        if (opts.outWidth <= 0 || opts.outHeight <= 0) return null;

        int maxDim = Math.max(opts.outWidth, opts.outHeight);
        int sample = 1;
        while (maxDim / sample > 512) {
            sample *= 2;
        }
        opts.inJustDecodeBounds = false;
        opts.inSampleSize = sample;
        Bitmap decoded = BitmapFactory.decodeFile(src.getAbsolutePath(), opts);
        if (decoded == null) return null;

        decoded = applyExifOrientation(src, decoded);

        int w = decoded.getWidth();
        int h = decoded.getHeight();
        float scale = 260f / Math.max(w, h);
        if (scale < 1f) {
            Bitmap scaled = Bitmap.createScaledBitmap(decoded, Math.max(1, Math.round(w * scale)), Math.max(1, Math.round(h * scale)), true);
            if (scaled != decoded) decoded.recycle();
            return scaled;
        }
        return decoded;
    }

    private static Bitmap applyExifOrientation(File src, Bitmap bitmap) {
        try {
            ExifInterface exif = new ExifInterface(src.getAbsolutePath());
            int orientation = exif.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL);
            Matrix matrix = new Matrix();
            switch (orientation) {
                case ExifInterface.ORIENTATION_ROTATE_90:
                    matrix.postRotate(90f);
                    break;
                case ExifInterface.ORIENTATION_ROTATE_180:
                    matrix.postRotate(180f);
                    break;
                case ExifInterface.ORIENTATION_ROTATE_270:
                    matrix.postRotate(270f);
                    break;
                case ExifInterface.ORIENTATION_FLIP_HORIZONTAL:
                    matrix.postScale(-1f, 1f);
                    break;
                case ExifInterface.ORIENTATION_FLIP_VERTICAL:
                    matrix.postScale(1f, -1f);
                    break;
                case ExifInterface.ORIENTATION_TRANSPOSE:
                    matrix.postRotate(90f);
                    matrix.postScale(-1f, 1f);
                    break;
                case ExifInterface.ORIENTATION_TRANSVERSE:
                    matrix.postRotate(270f);
                    matrix.postScale(-1f, 1f);
                    break;
                default:
                    return bitmap;
            }
            Bitmap rotated = Bitmap.createBitmap(bitmap, 0, 0, bitmap.getWidth(), bitmap.getHeight(), matrix, true);
            if (rotated != bitmap) bitmap.recycle();
            return rotated;
        } catch (Throwable ignored) {
            return bitmap;
        }
    }
}
