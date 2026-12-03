package com.tencent.mm;

import android.app.Activity;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.content.Context;
import android.os.Bundle;

import java.io.File;
import java.io.FileWriter;

/**
 * 微信「替身」：按 adb 指令发一条指定正文的应用内通知，然后立刻退出。
 *
 * 用法（宿主机）：
 *   adb shell am start -n com.tencent.mm/com.tencent.mm.ProbeActivity \
 *       --es body "好的" --es title "张三"
 *
 * 发完把「发了什么」写进 files/probe_result.txt，方便宿主机核对。
 */
public class ProbeActivity extends Activity {

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        post();
    }

    /**
     * 连续发多条时，第二次的 intent 会走这里——不处理的话只有第一条会真的发出去。
     */
    @Override
    protected void onNewIntent(android.content.Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        post();
    }

    private void post() {
        String body = extra("body", "好的");
        String title = extra("title", "张三");
        String channelId = extra("channel", "probe");

        NotificationManager manager =
                (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
        manager.createNotificationChannel(
                new NotificationChannel(channelId, "probe", NotificationManager.IMPORTANCE_DEFAULT));

        // bigtext 有值时用 BigTextStyle：于是通知里同时有 text 与 bigText
        // 两个**内容不同**的字段，用来复现「多段内容」的场景。
        String bigText = extra("bigtext", "");

        Notification.Builder builder = new Notification.Builder(this, channelId)
                .setContentTitle(title)
                .setContentText(body)
                .setSmallIcon(android.R.drawable.ic_dialog_info)
                .setAutoCancel(true);
        if (!bigText.isEmpty()) {
            builder.setStyle(new Notification.BigTextStyle().bigText(bigText));
        }
        Notification notification = builder.build();
        int id = (int) (System.currentTimeMillis() & 0x7fffffff);
        manager.notify(id, notification);

        try {
            File file = new File(getFilesDir(), "probe_result.txt");
            FileWriter writer = new FileWriter(file);
            writer.write("posted body=" + body + " title=" + title);
            writer.close();
        } catch (Exception ignored) {
            // 写不写不影响通知本身。
        }
    }

    private String extra(String key, String fallback) {
        String value = getIntent() == null ? null : getIntent().getStringExtra(key);
        return value == null ? fallback : value;
    }
}
