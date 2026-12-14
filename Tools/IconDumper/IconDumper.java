import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.BitmapDrawable;
import android.graphics.drawable.Drawable;
import android.os.Looper;
import java.io.File;
import java.io.FileOutputStream;
import java.lang.reflect.Method;
import java.util.List;

public class IconDumper {
    public static void main(String[] args) throws Exception {
        if (args.length < 1) {
            System.err.println("Usage: IconDumper <outDir>");
            System.exit(1);
        }
        File outDir = new File(args[0]);
        outDir.mkdirs();

        Looper.prepareMainLooper();
        Class<?> atClass = Class.forName("android.app.ActivityThread");
        Method sysMain = atClass.getMethod("systemMain");
        Object at = sysMain.invoke(null);
        Method getCtx = atClass.getMethod("getSystemContext");
        Context ctx = (Context) getCtx.invoke(at);
        PackageManager pm = ctx.getPackageManager();

        Intent intent = new Intent(Intent.ACTION_MAIN, null);
        intent.addCategory(Intent.CATEGORY_LAUNCHER);
        List<ResolveInfo> apps = pm.queryIntentActivities(intent, 0);

        int count = 0;
        for (ResolveInfo ri : apps) {
            String pkg = ri.activityInfo.packageName;
            File outFile = new File(outDir, pkg + ".png");
            if (outFile.exists()) continue;
            try {
                Drawable d = ri.loadIcon(pm);
                Bitmap bmp;
                if (d instanceof BitmapDrawable && ((BitmapDrawable) d).getBitmap() != null) {
                    Bitmap raw = ((BitmapDrawable) d).getBitmap();
                    bmp = Bitmap.createScaledBitmap(raw, 128, 128, true);
                } else {
                    bmp = Bitmap.createBitmap(128, 128, Bitmap.Config.ARGB_8888);
                    Canvas c = new Canvas(bmp);
                    d.setBounds(0, 0, 128, 128);
                    d.draw(c);
                }
                try (FileOutputStream fos = new FileOutputStream(outFile)) {
                    bmp.compress(Bitmap.CompressFormat.PNG, 95, fos);
                }
                count++;
            } catch (Throwable ignored) {}
        }
        System.out.println("DUMPED:" + count);
    }
}
