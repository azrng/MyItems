package com.azrng.myitems

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings
import android.util.AtomicFile
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZonedDateTime

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        try {
            val reminders = AndroidReminders(context)
            if (intent.action == AndroidReminders.DELIVER) {
                reminders.deliver(intent)
            } else {
                reminders.rearm(keepLate = intent.action != Intent.ACTION_BOOT_COMPLETED)
            }
        } catch (error: Exception) {
            Log.e("WarmPantryReminders", "本地提醒处理失败", error)
        }
    }
}

internal class AndroidReminders(private val context: Context) {
    companion object {
        const val DELIVER = "com.azrng.myitems.DELIVER_REMINDER"
        const val OPEN_EXPIRING = "com.azrng.myitems.OPEN_EXPIRING"
        const val CHANNEL_ID = "daily_summary"
        private const val PRIMARY = 210
        private const val FALLBACK = 211
        private const val DAILY_NOTIFICATION = 200
        private const val WEEKLY_NOTIFICATION = 201
        private const val LATE_WINDOW_MS = 3_600_000L
        private val WEEKLY_TIME = LocalTime.of(21, 0)
    }

    private val alarms = context.getSystemService(AlarmManager::class.java)
    private val notifications = context.getSystemService(NotificationManager::class.java)
    private val store = AtomicFile(File(context.noBackupFilesDir, "reminder-plan.json"))

    val canScheduleExact: Boolean
        get() = Build.VERSION.SDK_INT < Build.VERSION_CODES.S || alarms.canScheduleExactAlarms()

    val canNotify: Boolean
        get() = notifications.areNotificationsEnabled() &&
            notifications.getNotificationChannel(CHANNEL_ID)?.importance != NotificationManager.IMPORTANCE_NONE

    fun notificationSettings(): Intent {
        val blockedChannel = notifications.areNotificationsEnabled() && !canNotify
        val action = if (blockedChannel) Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS
            else Settings.ACTION_APP_NOTIFICATION_SETTINGS
        return Intent(action).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
            .putExtra(Settings.EXTRA_CHANNEL_ID, CHANNEL_ID)
    }

    fun replace(json: String) {
        val previous = read()
        val data = JSONObject()
            .put("plan", JSONObject(json))
            .put("delivered", previous?.optJSONObject("delivered") ?: JSONObject())
            .put("next", previous?.optJSONObject("next"))
        ensureChannel()
        arm(data, ZonedDateTime.now())
    }

    fun clear() {
        val data = read()
        if (data != null && data.has("plan")) {
            data.remove("plan")
            data.remove("next")
            write(data)
        }
        cancel(PRIMARY)
        cancel(FALLBACK)
        notifications.cancel(DAILY_NOTIFICATION)
        notifications.cancel(WEEKLY_NOTIFICATION)
    }

    fun rearm(keepLate: Boolean) {
        val data = read() ?: return
        if (data.has("plan")) arm(data, ZonedDateTime.now(), keepLate)
    }

    fun deliver(intent: Intent) {
        val data = read() ?: return
        val plan = data.optJSONObject("plan") ?: return
        val delivered = data.getJSONObject("delivered")
        val now = ZonedDateTime.now()
        val date = now.toLocalDate()
        val epoch = intent.getLongExtra("epoch", Long.MIN_VALUE)
        val day = date.toEpochDay()
        // 时区修改或重排后，已在广播队列里的旧闹钟不能触发新时段。
        val clock = now.toInstant().toEpochMilli()
        val dueToday = clock >= epoch && intent.getLongExtra("day", Long.MIN_VALUE) == day
        val dailyEpoch = at(date, dailyTime(plan), now.zone).toInstant().toEpochMilli()
        val weeklyEpoch = at(date, WEEKLY_TIME, now.zone).toInstant().toEpochMilli()
        val isSunday = date.dayOfWeek == DayOfWeek.SUNDAY
        val matchesDaily = intent.getBooleanExtra("daily", false) && dailyEpoch == epoch
        val matchesWeekly = intent.getBooleanExtra("weekly", false) && isSunday && weeklyEpoch == epoch
        val currentAlarm = dueToday && (matchesDaily || matchesWeekly)
        // 周日第一条非精确提醒若延迟到第二条的时段，可合并成一条通知。
        val daily = currentAlarm && dailyEpoch in epoch..clock && undelivered(delivered, "daily", day)
        val weekly = currentAlarm && isSunday && weeklyEpoch in epoch..clock && undelivered(delivered, "weekly", day)

        if (daily || weekly) {
            if (daily) delivered.put("daily", day)
            if (weekly) delivered.put("weekly", day)
        }
        // 先挂下一次，即使系统通知被禁用，授权后也能在下一时点继续投递。
        arm(data, now)
        if ((daily || weekly) && canNotify) show(plan, day, daily, weekly)
    }

    private fun arm(data: JSONObject, now: ZonedDateTime, keepLate: Boolean = true) {
        val plan = data.getJSONObject("plan")
        val delivered = data.getJSONObject("delivered")
        val occurrence = data.optJSONObject("next")?.takeIf {
            keepLate && canStillDeliver(it, plan, delivered, now)
        } ?: nextOccurrence(plan, delivered, now)
        data.put("next", occurrence)
        write(data)

        val epoch = occurrence.getLong("epoch")
        val intent = Intent(context, ReminderReceiver::class.java).setAction(DELIVER)
            .putExtra("epoch", epoch)
            .putExtra("day", occurrence.getLong("day"))
            .putExtra("daily", occurrence.getBoolean("daily"))
            .putExtra("weekly", occurrence.getBoolean("weekly"))
        // 精确权限被撤回时系统会清除精确闹钟。保留同一目标的非精确闹钟，投递按日期去重。
        alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, epoch, pending(FALLBACK, intent))
        if (canScheduleExact) {
            try {
                alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, epoch, pending(PRIMARY, intent))
            } catch (_: SecurityException) {
                cancel(PRIMARY)
            }
        } else {
            cancel(PRIMARY)
        }
    }

    private fun canStillDeliver(next: JSONObject, plan: JSONObject, delivered: JSONObject, now: ZonedDateTime): Boolean {
        val today = now.toLocalDate()
        val day = today.toEpochDay()
        val epoch = next.getLong("epoch")
        val delay = now.toInstant().toEpochMilli() - epoch
        if (next.getLong("day") != day || delay !in 0L..LATE_WINDOW_MS) return false
        // 保存设置或刷新库存时，不能覆盖同一钟点仍在系统投递窗口内的提醒。
        val daily = next.getBoolean("daily") && undelivered(delivered, "daily", day) &&
            at(today, dailyTime(plan), now.zone).toInstant().toEpochMilli() == epoch
        val weekly = next.getBoolean("weekly") && undelivered(delivered, "weekly", day) &&
            at(today, WEEKLY_TIME, now.zone).toInstant().toEpochMilli() == epoch
        return daily || weekly
    }

    private fun nextOccurrence(plan: JSONObject, delivered: JSONObject, now: ZonedDateTime): JSONObject {
        val today = now.toLocalDate()
        val dailyTime = dailyTime(plan)
        val todayDaily = at(today, dailyTime, now.zone)
        val daily = if (todayDaily.isAfter(now) && undelivered(delivered, "daily", today.toEpochDay())) {
            todayDaily
        } else {
            at(today.plusDays(1), dailyTime, now.zone)
        }
        val sunday = today.plusDays((7 - today.dayOfWeek.value).toLong())
        val thisWeekly = at(sunday, WEEKLY_TIME, now.zone)
        val weekly = if (thisWeekly.isAfter(now) && undelivered(delivered, "weekly", sunday.toEpochDay())) {
            thisWeekly
        } else {
            at(sunday.plusWeeks(1), WEEKLY_TIME, now.zone)
        }
        val next = minOf(daily, weekly)
        return JSONObject()
            .put("epoch", next.toInstant().toEpochMilli())
            .put("day", next.toLocalDate().toEpochDay())
            .put("daily", next == daily)
            .put("weekly", next == weekly)
    }

    private fun show(plan: JSONObject, day: Long, daily: Boolean, weekly: Boolean) {
        val weeklyBody = if (weekly) weeklyBody(plan, LocalDate.ofEpochDay(day)) else ""
        var title = "📚 本周小结"
        var body = weeklyBody
        if (daily) {
            val timeline = plan.getJSONArray("daily")
            var low = 0
            var high = timeline.length()
            while (low + 1 < high) {
                val middle = (low + high) / 2
                if (timeline.getJSONArray(middle).getLong(0) <= day) low = middle else high = middle
            }
            val summary = timeline.getJSONArray(low)
            title = summary.getString(1)
            body = summary.getString(2)
            if (weekly) body += "\n本周小结：$weeklyBody"
        }
        ensureChannel()
        val launch = Intent(context, MainActivity::class.java).setAction(OPEN_EXPIRING)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val open = PendingIntent.getActivity(context, DAILY_NOTIFICATION, launch, PendingIntent.FLAG_IMMUTABLE)
        val notification = Notification.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.app_icon)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        notifications.notify(if (daily) DAILY_NOTIFICATION else WEEKLY_NOTIFICATION, notification)
    }

    private fun weeklyBody(plan: JSONObject, date: LocalDate): String {
        val logs = plan.optJSONArray("weekly") ?: JSONArray()
        val zone = ZoneId.systemDefault()
        val from = at(date.minusWeeks(1), WEEKLY_TIME, zone).toInstant().toEpochMilli()
        val end = at(date, WEEKLY_TIME, zone).toInstant().toEpochMilli()
        var consumed = 0
        var archived = 0
        val saved = mutableSetOf<String>()
        for (index in 0 until logs.length()) {
            val log = logs.getJSONArray(index)
            if (log.getLong(0) !in (from + 1)..end) continue
            if (log.getBoolean(1)) {
                consumed++
                if (log.optLong(3, Long.MIN_VALUE) >= end) saved.add(log.getString(2))
            } else {
                archived++
            }
        }
        return "本周消耗 $consumed 件 · 归档 $archived 件 · 挽救 ${saved.size} 件临期"
    }

    private fun ensureChannel() = notifications.createNotificationChannel(
        NotificationChannel(CHANNEL_ID, "临期每日摘要", NotificationManager.IMPORTANCE_DEFAULT).apply {
            description = "临期与已过期摘要及周日小结"
        }
    )

    private fun pending(id: Int, intent: Intent) =
        PendingIntent.getBroadcast(context, id, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

    private fun cancel(id: Int) {
        val old = PendingIntent.getBroadcast(
            context, id, Intent(context, ReminderReceiver::class.java).setAction(DELIVER),
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
        )
        if (old != null) {
            alarms.cancel(old)
            old.cancel()
        }
    }

    private fun dailyTime(plan: JSONObject) = LocalTime.of(plan.getInt("hour"), plan.getInt("minute"))

    private fun at(date: LocalDate, time: LocalTime, zone: ZoneId) = date.atTime(time).atZone(zone)

    private fun undelivered(delivered: JSONObject, key: String, day: Long) =
        delivered.optLong(key, Long.MIN_VALUE) != day

    private fun read(): JSONObject? = try {
        JSONObject(store.readFully().decodeToString())
    } catch (_: java.io.FileNotFoundException) {
        null
    }

    private fun write(data: JSONObject) {
        val stream = store.startWrite()
        try {
            stream.write(data.toString().encodeToByteArray())
            store.finishWrite(stream)
        } catch (error: Exception) {
            store.failWrite(stream)
            throw error
        }
    }
}
