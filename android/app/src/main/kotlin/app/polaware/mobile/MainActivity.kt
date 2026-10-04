package app.polaware.mobile

import android.Manifest
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.CalendarContract
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * SPEC-029A: POLAWARE's own, first-party, READ-ONLY calendar-availability
 * bridge.
 *
 * Added because the maintained third-party plugin considered for this
 * (`device_calendar_plus` 0.8.0) failed this app's hard
 * no-`WRITE_CALENDAR`-ever stop-gate: its own `PermissionService`
 * unconditionally requires `WRITE_CALENDAR` to be DECLARED in the
 * manifest just to check permission status, and has no representable
 * "read-only granted" tier at all (see the SPEC's Phase 1 audit of its
 * source). This file is the ONLY Android code that touches
 * [CalendarContract]. There is no create/update/delete method anywhere
 * below, on purpose — POLAWARE never writes to the calendar, at any
 * layer, in V1.
 *
 * The Dart side (`platform_calendar_availability_adapter.dart`) is the
 * ONLY caller of this channel; the pure classification logic
 * (`availability_sanitizer.dart`) lives entirely in Dart — this file only
 * ever returns already-stripped, privacy-minimal facts: start/end (UTC
 * epoch millis), all-day, status, availability. No title, description,
 * location, organizer, attendee, calendar name, account/provider name, or
 * any event/calendar id crosses this boundary.
 */
class MainActivity : FlutterActivity() {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var pendingPermissionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "checkPermission" -> result.success(currentPermissionStatus())
                    "requestPermission" -> requestPermission(result)
                    "eventsOverlapping" -> {
                        val windowStartMillis = call.argument<Long>("windowStartMillis")
                        val windowEndMillis = call.argument<Long>("windowEndMillis")
                        if (windowStartMillis == null || windowEndMillis == null) {
                            result.error("invalid_args", "windowStartMillis/windowEndMillis required", null)
                        } else {
                            queryEventsOverlapping(windowStartMillis, windowEndMillis, result)
                        }
                    }
                    "openAppSettings" -> {
                        openAppSettingsPage()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun hasReadCalendarPermission(): Boolean =
        ContextCompat.checkSelfPermission(this, Manifest.permission.READ_CALENDAR) ==
            PackageManager.PERMISSION_GRANTED

    private fun permissionPrefs(): SharedPreferences =
        getSharedPreferences("polaware_availability_permission", MODE_PRIVATE)

    /**
     * [ContextCompat.checkSelfPermission] alone cannot distinguish "never
     * asked" from "explicitly denied" — both read as denied. This mirrors
     * the standard Android pattern for that distinction: a small
     * SharedPreferences flag recording that a denial has happened,
     * combined with [ActivityCompat.shouldShowRequestPermissionRationale]
     * (which the OS itself flips to `false` once a denial becomes
     * permanent). Holds no calendar data — just this one boolean.
     */
    private fun currentPermissionStatus(): String {
        if (hasReadCalendarPermission()) return "granted"
        val deniedBefore = permissionPrefs().getBoolean(PREF_DENIED_BEFORE, false)
        val canAskAgain = ActivityCompat.shouldShowRequestPermissionRationale(
            this,
            Manifest.permission.READ_CALENDAR,
        )
        return if (deniedBefore && !canAskAgain) "denied" else "notDetermined"
    }

    /** The ONLY path that shows the OS permission dialog — called only in
     * direct response to the Dart layer's own explicit "Connect calendar"
     * flow (see `AvailabilityController.connect`), never automatically. */
    private fun requestPermission(result: MethodChannel.Result) {
        if (hasReadCalendarPermission()) {
            result.success("granted")
            return
        }
        pendingPermissionResult = result
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.READ_CALENDAR),
            READ_CALENDAR_REQUEST_CODE,
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != READ_CALENDAR_REQUEST_CODE) return
        val result = pendingPermissionResult ?: return
        pendingPermissionResult = null

        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        if (!granted) {
            permissionPrefs().edit().putBoolean(PREF_DENIED_BEFORE, true).apply()
        }
        result.success(if (granted) "granted" else "denied")
    }

    /**
     * Queries [CalendarContract.Instances] — NOT the raw `Events` table —
     * so recurring events are already OS-expanded into concrete
     * occurrences within `[windowStartMillis, windowEndMillis]`, per this
     * SPEC's explicit "prefer Instances over Events" rule. Projection is
     * deliberately narrow (begin/end/all-day/status/availability only);
     * runs off the main thread since a `ContentResolver` query can block.
     */
    private fun queryEventsOverlapping(windowStartMillis: Long, windowEndMillis: Long, result: MethodChannel.Result) {
        if (!hasReadCalendarPermission()) {
            result.error("permission_denied", "READ_CALENDAR not granted", null)
            return
        }
        Thread {
            try {
                val projection = arrayOf(
                    CalendarContract.Instances.BEGIN,
                    CalendarContract.Instances.END,
                    CalendarContract.Instances.ALL_DAY,
                    CalendarContract.Instances.STATUS,
                    CalendarContract.Instances.AVAILABILITY,
                )
                val events = ArrayList<Map<String, Any?>>()
                CalendarContract.Instances.query(contentResolver, projection, windowStartMillis, windowEndMillis)
                    ?.use { cursor ->
                        val beginIdx = cursor.getColumnIndexOrThrow(CalendarContract.Instances.BEGIN)
                        val endIdx = cursor.getColumnIndexOrThrow(CalendarContract.Instances.END)
                        val allDayIdx = cursor.getColumnIndexOrThrow(CalendarContract.Instances.ALL_DAY)
                        val statusIdx = cursor.getColumnIndexOrThrow(CalendarContract.Instances.STATUS)
                        val availabilityIdx = cursor.getColumnIndexOrThrow(CalendarContract.Instances.AVAILABILITY)
                        while (cursor.moveToNext()) {
                            events.add(
                                mapOf(
                                    "startMillis" to cursor.getLong(beginIdx),
                                    "endMillis" to cursor.getLong(endIdx),
                                    "allDay" to (cursor.getInt(allDayIdx) != 0),
                                    "status" to statusCode(cursor.getInt(statusIdx)),
                                    "availability" to availabilityCode(cursor.getInt(availabilityIdx)),
                                ),
                            )
                        }
                    }
                mainHandler.post { result.success(events) }
            } catch (e: Exception) {
                // Deliberately no exception message/detail forwarded — never
                // risk surfacing calendar-derived content through an error
                // payload. The Dart adapter treats any error as "unknown"
                // (fail open) regardless of the code/message.
                mainHandler.post { result.error("query_failed", "Calendar query failed", null) }
            }
        }.start()
    }

    private fun statusCode(status: Int): String = when (status) {
        CalendarContract.Events.STATUS_CONFIRMED -> "confirmed"
        CalendarContract.Events.STATUS_TENTATIVE -> "tentative"
        CalendarContract.Events.STATUS_CANCELED -> "cancelled"
        else -> "unknown"
    }

    private fun availabilityCode(availability: Int): String = when (availability) {
        CalendarContract.Events.AVAILABILITY_BUSY -> "busy"
        CalendarContract.Events.AVAILABILITY_FREE -> "free"
        CalendarContract.Events.AVAILABILITY_TENTATIVE -> "tentative"
        else -> "unknown"
    }

    /** Availability-specific settings deep link only — not a generic
     * settings bridge (see this SPEC's "keep the bridge availability-
     * specific" rule). */
    private fun openAppSettingsPage() {
        val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
            data = Uri.fromParts("package", packageName, null)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK
        }
        startActivity(intent)
    }

    companion object {
        private const val CHANNEL = "polaware/availability"
        private const val READ_CALENDAR_REQUEST_CODE = 4287
        private const val PREF_DENIED_BEFORE = "denied_before"
    }
}
