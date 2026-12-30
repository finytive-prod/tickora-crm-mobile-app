package com.tickora.crm

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.ContactsContract
import android.provider.Settings
import android.util.Log
import android.view.Display
import android.view.Gravity
import android.view.LayoutInflater
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.widget.Button
import android.widget.ImageView
import android.widget.TextView
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import kotlin.math.abs

/**
 * Floating Overlay Manager that renders a draggable CardView overlay
 * directly to WindowManager during active phone calls.
 *
 * Compatible with Android 14+ via WindowContext and direct WindowManager integration.
 */

object FloatingOverlayManager {

    private val mainHandler = Handler(Looper.getMainLooper())
    private var windowManager: WindowManager? = null
    private var floatingView: View? = null
    private var layoutParams: WindowManager.LayoutParams? = null

    @Volatile
    var isShowing: Boolean = false
        private set

    @Volatile
    var currentPhoneNumber: String = ""
        private set

    private fun wakeDevice(context: Context) {
        try {
            val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
            if (pm != null) {
                @Suppress("DEPRECATION")
                val wakeLock = pm.newWakeLock(
                    PowerManager.SCREEN_BRIGHT_WAKE_LOCK or
                            PowerManager.ACQUIRE_CAUSES_WAKEUP or
                            PowerManager.ON_AFTER_RELEASE,
                    "TickoraCRM:CallOverlayWake"
                )
                wakeLock.acquire(10000L)
            }
        } catch (e: Exception) {
            Log.w(TAG, "Could not acquire WakeLock", e)
        }
    }

    fun show(
        context: Context,
        phoneNumber: String,
        contactName: String = "",
        isTracked: Boolean = false
    ) {
        wakeDevice(context)
        mainHandler.post {
            showInternal(context.applicationContext, phoneNumber, contactName, isTracked)
        }
    }

    /**
     * Called when the call ends (IDLE). Removes overlay and wipes all call data.
     */
    fun hide() {
        mainHandler.post {
            CallReceiver.clearCallData()
            hideInternal()
        }
    }

    /**
     * Called when the user clicks 'X' or taps an action button ('View Details' / 'Add Lead').
     */
    fun dismissAndReset() {
        mainHandler.post {
            CallReceiver.dismissCurrentCall()
            hideInternal()
        }
    }

    @Volatile
    var currentLeadId: String = ""
        private set

    @Volatile
    var currentLeadName: String = ""
        private set

    @Volatile
    var isCurrentLeadExisting: Boolean = false
        private set

    @Volatile
    var currentBadgeMessage: String = ""
        private set

    @Volatile
    var currentAssignedToName: String = ""
        private set

    @Volatile
    var isAssignedToOther: Boolean = false
        private set

    @Volatile
    var isAssignedToMe: Boolean = false
        private set

    @Volatile
    var isQuickAdding: Boolean = false
        private set

    fun updateLeadInfo(
        phoneNumber: String,
        leadName: String,
        leadId: String,
        isExisting: Boolean,
        badgeMessage: String,
        assignedToName: String = "",
        isAssignedToOther: Boolean = false,
        isAssignedToMe: Boolean = false
    ) {
        mainHandler.post {
            Log.d(TAG, "updateLeadInfo: phone=$phoneNumber, name=$leadName, isExisting=$isExisting, badge=$badgeMessage, assignedTo=$assignedToName, isOther=$isAssignedToOther, isMe=$isAssignedToMe")
            if (isExisting ||
                badgeMessage.contains("FAILED", ignoreCase = true) ||
                badgeMessage.contains("QUEUED", ignoreCase = true)) {
                isQuickAdding = false
            }
            val cleanCurrent = currentPhoneNumber.replace("[^0-9]".toRegex(), "")
            val cleanIncoming = phoneNumber.replace("[^0-9]".toRegex(), "")
            val last10Current = if (cleanCurrent.length >= 10) cleanCurrent.takeLast(10) else cleanCurrent
            val last10Incoming = if (cleanIncoming.length >= 10) cleanIncoming.takeLast(10) else cleanIncoming

            val isCurrentPlaceholder = currentPhoneNumber.isBlank() ||
                currentPhoneNumber.equals("Unknown Number", ignoreCase = true) ||
                currentPhoneNumber.equals("Incoming Call", ignoreCase = true)
            val matches = isCurrentPlaceholder ||
                currentPhoneNumber == phoneNumber ||
                (last10Current.isNotEmpty() && last10Incoming.isNotEmpty() && (last10Current == last10Incoming || cleanCurrent.endsWith(last10Incoming) || cleanIncoming.endsWith(last10Current)))

            if (matches) {
                if (currentPhoneNumber.isBlank() || currentPhoneNumber == "Unknown Number") {
                    currentPhoneNumber = phoneNumber
                }
                currentLeadName = leadName
                currentLeadId = leadId
                isCurrentLeadExisting = isExisting
                currentBadgeMessage = badgeMessage
                currentAssignedToName = assignedToName
                this.isAssignedToOther = isAssignedToOther
                this.isAssignedToMe = isAssignedToMe

                val view = floatingView
                if (view != null) {
                    val appContext = view.context
                    updateCardContent(
                        context = appContext,
                        view = view,
                        phoneNumber = currentPhoneNumber,
                        contactName = if (isExisting && leadName.isNotBlank()) leadName else view.findViewById<TextView>(R.id.tvCallerName)?.text?.toString().orEmpty(),
                        isTracked = isExisting,
                        badgeText = badgeMessage,
                        leadId = leadId,
                        assignedToName = assignedToName,
                        isAssignedToOther = isAssignedToOther,
                        isAssignedToMe = isAssignedToMe
                    )
                }
            }
        }
    }

    private const val TAG = "FloatingOverlayManager"

    @SuppressLint("ClickableViewAccessibility", "InflateParams")
    private fun showInternal(
        appContext: Context,
        phoneNumber: String,
        contactName: String,
        isTracked: Boolean
    ) {
        Log.d(TAG, "showInternal called for number: $phoneNumber")

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && !Settings.canDrawOverlays(appContext)) {
            Log.w(TAG, "Cannot show overlay: SYSTEM_ALERT_WINDOW permission is NOT granted!")
            return
        }

        if (CallReceiver.isCurrentCallDismissed &&
            currentPhoneNumber.isNotBlank() &&
            currentPhoneNumber == phoneNumber) {
            Log.d(TAG, "Call was explicitly dismissed by user. Skipping.")
            return
        }

        val currentDigits = currentPhoneNumber.replace("[^0-9]".toRegex(), "")
        val newDigits = phoneNumber.replace("[^0-9]".toRegex(), "")
        val isDifferentNumber = currentPhoneNumber.isNotBlank() &&
            !currentPhoneNumber.equals("Unknown Number", ignoreCase = true) &&
            !currentPhoneNumber.equals("Incoming Call", ignoreCase = true) &&
            currentPhoneNumber != phoneNumber &&
            (currentDigits.length < 7 || newDigits.length < 7 ||
                !newDigits.endsWith(currentDigits.takeLast(10)) &&
                !currentDigits.endsWith(newDigits.takeLast(10)))

        if (isDifferentNumber) {
            currentLeadName = ""
            currentLeadId = ""
            isCurrentLeadExisting = isTracked
            currentBadgeMessage = ""
            currentAssignedToName = ""
            isAssignedToOther = false
            isAssignedToMe = false
            isQuickAdding = false
        }

        currentPhoneNumber = phoneNumber

        // Resolve contact name from device contacts if not provided
        val resolvedName = if (contactName.isNotBlank()) {
            contactName
        } else {
            resolveContactName(appContext, phoneNumber)
        }
        val isRecognized = isTracked || isCurrentLeadExisting
        val displayName = when {
            isCurrentLeadExisting && currentLeadName.isNotBlank() -> currentLeadName
            contactName.isNotBlank() -> contactName
            resolvedName.isNotBlank() -> resolvedName
            else -> "Unknown Caller"
        }
        val displayBadge = when {
            currentBadgeMessage.isNotBlank() -> currentBadgeMessage
            isRecognized -> "LEAD ALREADY EXISTS"
            else -> "NEW NUMBER"
        }

        // Notify Flutter over MethodChannel to check if lead exists in CRM, or fall back natively
        val digitsOnly = phoneNumber.replace("[^0-9]".toRegex(), "")
        if (digitsOnly.length >= 7) {
            val channel = MainActivity.methodChannelInstance
            if (channel != null) {
                try {
                    mainHandler.post {
                        channel.invokeMethod("onCallDetected", mapOf("phoneNumber" to phoneNumber))
                    }
                } catch (e: Exception) {
                    Log.e(TAG, "Error notifying Flutter about call", e)
                    lookupLeadNative(appContext, phoneNumber)
                }
            } else {
                lookupLeadNative(appContext, phoneNumber)
            }
        }

        val windowType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }

        // Obtain visual WindowManager (using WindowContext on Android 12+ for lock-screen overlay)
        val visualContext = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                appContext.createWindowContext(windowType, null)
            } catch (e: Exception) {
                Log.w(TAG, "Failed to create WindowContext, using appContext", e)
                appContext
            }
        } else {
            appContext
        }

        val wm = try {
            visualContext.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        } catch (e: Exception) {
            Log.e(TAG, "Failed to get WindowManager", e)
            null
        } ?: return
        windowManager = wm

        // If overlay is already attached, simply update its content smoothly
        if (floatingView != null) {
            Log.d(TAG, "Overlay already visible, updating content for $phoneNumber")
            updateCardContent(
                context = visualContext,
                view = floatingView!!,
                phoneNumber = phoneNumber,
                contactName = displayName,
                isTracked = isRecognized,
                badgeText = displayBadge,
                leadId = currentLeadId,
                assignedToName = currentAssignedToName,
                isAssignedToOther = isAssignedToOther,
                isAssignedToMe = isAssignedToMe
            )
            return
        }

        // Inflate overlay layout with a themed context wrapper to ensure all theme attributes resolve
        val themedContext = android.view.ContextThemeWrapper(visualContext, android.R.style.Theme_DeviceDefault_DayNight)
        val inflater = LayoutInflater.from(themedContext)
        val view = try {
            inflater.inflate(R.layout.layout_floating_card, null)
        } catch (e: Exception) {
            Log.e(TAG, "Error inflating layout_floating_card", e)
            return
        }
        floatingView = view

        @Suppress("DEPRECATION")
        val overlayFlags = WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH or
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN

        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            windowType,
            overlayFlags,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.CENTER
            x = 0
            y = 0
        }
        layoutParams = params

        setupInteractions(themedContext, view, params, wm, phoneNumber, displayName, isRecognized)

        try {
            wm.addView(view, params)
            isShowing = true
            Log.i(TAG, "Floating overlay successfully shown for $phoneNumber")
        } catch (e: Exception) {
            Log.e(TAG, "Failed to add overlay view to WindowManager", e)
            floatingView = null
            isShowing = false
        }
    }

    private fun setupInteractions(
        context: Context,
        view: View,
        params: WindowManager.LayoutParams,
        wm: WindowManager,
        phoneNumber: String,
        contactName: String,
        isTracked: Boolean
    ) {
        val cardView = view.findViewById<View>(R.id.floatingCardView) ?: view
        val btnClose = view.findViewById<ImageView>(R.id.btnCloseOverlay)

        val displayBadge = if (currentBadgeMessage.isNotBlank()) currentBadgeMessage else (if (isTracked) "LEAD ALREADY EXISTS" else "NEW NUMBER")
        updateCardContent(
            context = context,
            view = view,
            phoneNumber = phoneNumber,
            contactName = contactName,
            isTracked = isTracked,
            badgeText = displayBadge,
            leadId = currentLeadId,
            assignedToName = currentAssignedToName,
            isAssignedToOther = isAssignedToOther,
            isAssignedToMe = isAssignedToMe
        )

        btnClose?.setOnClickListener {
            dismissAndReset()
        }

        val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
        var initialX = 0
        var initialY = 0
        var initialTouchX = 0f
        var initialTouchY = 0f
        var isDragging = false

        cardView.setOnTouchListener { _, event ->
            when (event.action) {
                MotionEvent.ACTION_DOWN -> {
                    initialX = params.x
                    initialY = params.y
                    initialTouchX = event.rawX
                    initialTouchY = event.rawY
                    isDragging = false
                    false
                }
                MotionEvent.ACTION_MOVE -> {
                    val deltaX = (event.rawX - initialTouchX).toInt()
                    val deltaY = (event.rawY - initialTouchY).toInt()

                    if (!isDragging && (abs(deltaX) > touchSlop || abs(deltaY) > touchSlop)) {
                        isDragging = true
                    }

                    if (isDragging) {
                        params.x = initialX + deltaX
                        params.y = initialY + deltaY
                        try {
                            wm.updateViewLayout(view, params)
                        } catch (e: Exception) {
                            e.printStackTrace()
                        }
                        true
                    } else {
                        false
                    }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    val wasDragging = isDragging
                    isDragging = false
                    wasDragging
                }
                else -> false
            }
        }
    }

    private fun updateCardContent(
        context: Context,
        view: View,
        phoneNumber: String,
        contactName: String,
        isTracked: Boolean,
        badgeText: String = "",
        leadId: String = "",
        assignedToName: String = "",
        isAssignedToOther: Boolean = false,
        isAssignedToMe: Boolean = false
    ) {
        val tvStatusBadge: TextView = view.findViewById(R.id.tvStatusBadge)
        val tvCallerName: TextView = view.findViewById(R.id.tvCallerName)
        val tvCallerNumber: TextView = view.findViewById(R.id.tvCallerNumber)
        val tvLeadMessage: TextView? = view.findViewById(R.id.tvLeadMessage)
        val btnCardAction: Button = view.findViewById(R.id.btnCardAction)

        tvCallerNumber.text = phoneNumber.ifBlank { "Unknown Number" }

        if (isAssignedToOther) {
            // Case 1: Assigned to other staff -> Show whom it is assigned to and hide Invite/action button
            val cleanAssigned = assignedToName.trim().let {
                if (it.equals("null", ignoreCase = true) || it.isBlank()) "Another Staff" else it
            }
            tvStatusBadge.text = "ASSIGNED TO ${cleanAssigned.uppercase()}"
            tvStatusBadge.setBackgroundResource(R.drawable.bg_badge_tracked)
            tvStatusBadge.setTextColor(ContextCompat.getColor(context, R.color.badge_tracked_text))

            val cleanName = contactName.trim().let {
                if (it.equals("null", ignoreCase = true) || it.isBlank()) "Existing Lead" else it
            }
            tvCallerName.text = cleanName
            tvLeadMessage?.text = "Assigned to: $cleanAssigned"
            tvLeadMessage?.visibility = View.VISIBLE

            btnCardAction.visibility = View.GONE
            btnCardAction.setOnClickListener(null)
        } else if (isTracked || isCurrentLeadExisting) {
            // Case 2: Assigned to current user or existing in CRM -> allow viewing details
            btnCardAction.visibility = View.VISIBLE
            btnCardAction.alpha = 1.0f
            tvStatusBadge.text = if (badgeText.isNotBlank()) badgeText else "LEAD ALREADY EXISTS"
            tvStatusBadge.setBackgroundResource(R.drawable.bg_badge_tracked)
            tvStatusBadge.setTextColor(ContextCompat.getColor(context, R.color.badge_tracked_text))

            tvCallerName.text = contactName.ifBlank { "Existing Lead" }
            tvLeadMessage?.text = "Lead already exists in CRM"
            tvLeadMessage?.visibility = View.VISIBLE

            btnCardAction.text = "View Details"
            btnCardAction.isEnabled = true
            val targetLeadId = if (leadId.isNotBlank()) leadId else currentLeadId
            btnCardAction.setOnClickListener {
                openAppWithAction(context, "ACTION_VIEW_DETAILS", phoneNumber, targetLeadId)
            }
        } else {
            // Case 3: Not assigned to anyone (or new number) -> ONLY allow tapping the Invite button
            val isQueued = badgeText.contains("QUEUED", ignoreCase = true)
            btnCardAction.visibility = View.VISIBLE
            btnCardAction.alpha = 1.0f
            tvStatusBadge.text = if (badgeText.isNotBlank()) badgeText else "NEW NUMBER"
            tvStatusBadge.setBackgroundResource(R.drawable.bg_badge_untracked)
            tvStatusBadge.setTextColor(ContextCompat.getColor(context, R.color.badge_untracked_text))

            tvCallerName.text = contactName.ifBlank { "Unknown Lead" }
            if (isQueued) {
                tvLeadMessage?.text = "Saved locally — call will sync to lead"
                tvLeadMessage?.visibility = View.VISIBLE
            } else {
                tvLeadMessage?.visibility = View.GONE
            }

            if (isQuickAdding) {
                btnCardAction.text = "Inviting..."
                btnCardAction.isEnabled = false
            } else {
                btnCardAction.text = when {
                    isQueued -> "Retry Now"
                    badgeText.contains("FAILED", ignoreCase = true) -> "Retry Invite"
                    else -> "Invite"
                }
                btnCardAction.isEnabled = true
                btnCardAction.setOnClickListener {
                    btnCardAction.text = "Inviting..."
                    btnCardAction.isEnabled = false
                    quickAddLeadFromOverlay(phoneNumber, context)
                }
            }
        }
    }

    private fun quickAddLeadFromOverlay(phoneNumber: String, context: Context) {
        var activePhone = phoneNumber
        if (activePhone.replace("[^0-9]".toRegex(), "").length < 7) {
            val fallback = listOfNotNull(
                CallReceiver.lastRingingNumber,
                CallReceiver.lastOutgoingNumber,
                CallReceiver.queryLatestCallLogNumber(context)
            ).firstOrNull { it.replace("[^0-9]".toRegex(), "").length >= 7 } ?: ""

            if (fallback.isNotBlank()) {
                activePhone = fallback
                currentPhoneNumber = fallback
            }
        }

        val digits = activePhone.replace("[^0-9]".toRegex(), "")
        if (digits.length < 5) {
            isQuickAdding = false
            floatingView?.findViewById<Button>(R.id.btnCardAction)?.apply {
                text = "Invite"
                isEnabled = true
            }
            android.widget.Toast.makeText(context, "Waiting for phone number...", android.widget.Toast.LENGTH_SHORT).show()
            return
        }

        isQuickAdding = true
        val channel = MainActivity.methodChannelInstance
        if (channel != null) {
            try {
                mainHandler.post {
                    try {
                        channel.invokeMethod(
                            "onQuickAddLeadFromOverlay",
                            mapOf("phoneNumber" to activePhone),
                            object : MethodChannel.Result {
                                override fun success(result: Any?) {}
                                override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
                                    Log.w(TAG, "Channel quick add error ($errorCode), falling back to native")
                                    performNativeQuickInvite(context, activePhone)
                                }
                                override fun notImplemented() {
                                    Log.w(TAG, "Channel quick add notImplemented, falling back to native")
                                    performNativeQuickInvite(context, activePhone)
                                }
                            }
                        )
                    } catch (e: Exception) {
                        Log.w(TAG, "Channel quick add failed, falling back to native", e)
                        performNativeQuickInvite(context, activePhone)
                    }
                }
            } catch (e: Exception) {
                Log.w(TAG, "Error scheduling channel quick add, falling back to native", e)
                performNativeQuickInvite(context, activePhone)
            }
        } else {
            Log.d(TAG, "methodChannelInstance is null, performing direct background invite from overlay")
            performNativeQuickInvite(context, activePhone)
        }
    }

    private fun JSONObject.optCleanString(key: String): String {
        if (isNull(key)) return ""
        val value = optString(key, "").trim()
        return if (value.equals("null", ignoreCase = true)) "" else value
    }

    private fun lookupLeadNative(context: Context, phoneNumber: String) {
        Thread {
            try {
                val digits = phoneNumber.replace("[^0-9]".toRegex(), "")
                if (digits.length < 7) return@Thread
                val last10 = if (digits.length >= 10) digits.takeLast(10) else digits

                val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                val token = (prefs.getString("flutter.token", null)
                    ?: prefs.getString("flutter.oauth_access_token", null)
                    ?: "").trim()
                if (token.isEmpty()) return@Thread

                val leadsBase = (prefs.getString("flutter.overlay_leads_base_url", null) ?: "")
                    .trim()
                    .ifEmpty { "https://qa.69-46-84-35.sslip.io/api/crm/lead-service" }
                    .trimEnd('/')
                val tenantId = (prefs.getString("flutter.organizationId", null)
                    ?: prefs.getString("flutter.tenantId", null)
                    ?: "").trim()

                val conn = (URL("$leadsBase/leads/search/number?phone=${URLEncoder.encode(last10, "UTF-8")}")
                    .openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    connectTimeout = 5000
                    readTimeout = 5000
                    setRequestProperty("Accept", "application/json")
                    setRequestProperty("Authorization", "Bearer $token")
                    if (tenantId.isNotEmpty()) setRequestProperty("X-Tenant-ID", tenantId)
                }

                if (conn.responseCode in 200..299) {
                    val bodyStr = conn.inputStream.bufferedReader().use { it.readText() }
                    val data = JSONObject(bodyStr).optJSONObject("data")
                    if (data != null) {
                        val leadId = data.optCleanString("leadId").ifBlank { data.optCleanString("id") }
                        val alreadyMapped = data.optBoolean("alreadyMapped", false) || leadId.isNotEmpty()
                        if (alreadyMapped) {
                            val leadName = data.optCleanString("name").ifBlank {
                                data.optCleanString("leadNumber").ifBlank { "Existing Lead" }
                            }
                            val assignedToId = data.optCleanString("assignedToId").ifBlank {
                                data.optCleanString("ownerUserId")
                            }
                            var assignedToName = data.optCleanString("assignedToName").ifBlank {
                                data.optCleanString("assignedToInfo").ifBlank {
                                    data.optCleanString("assignedToRole")
                                }
                            }
                            val canView = data.optBoolean("canView", true)

                            val currentUserId = (prefs.getString("flutter.userId", "") ?: "").trim()
                            val currentUserName = (prefs.getString("flutter.userName", "") ?: "").trim().lowercase()
                            val cleanAssigned = assignedToName.lowercase()
                            val isUnassigned = assignedToName.isEmpty() ||
                                cleanAssigned in listOf("unassigned", "null", "n/a", "none")

                            val isMine = if (assignedToId.isNotEmpty() && currentUserId.isNotEmpty()) {
                                assignedToId == currentUserId
                            } else if (!isUnassigned || assignedToId.isNotEmpty()) {
                                currentUserName.isNotEmpty() &&
                                    cleanAssigned.substringBefore(" - ").trim() == currentUserName &&
                                    canView
                            } else {
                                canView
                            }

                            val isOther = !isMine || !canView
                            if (isOther && isUnassigned) assignedToName = "Another Staff"

                            updateLeadInfo(
                                phoneNumber = phoneNumber,
                                leadName = leadName,
                                leadId = if (isOther && !canView) "" else leadId,
                                isExisting = true,
                                badgeMessage = if (isOther) "ASSIGNED TO ${assignedToName.uppercase()}" else "LEAD ALREADY EXISTS",
                                assignedToName = assignedToName,
                                isAssignedToOther = isOther,
                                isAssignedToMe = !isOther
                            )
                        }
                    }
                }
                conn.disconnect()
            } catch (e: Exception) {
                Log.w(TAG, "Native overlay lookup failed: ${e.message}")
            }
        }.start()
    }

    private fun upsertNativePendingInvite(
        prefs: android.content.SharedPreferences,
        phoneToSave: String,
        userId: String,
        leadCreated: Boolean
    ) {
        try {
            val raw = prefs.getString("flutter.pending_overlay_quick_invites", null)
            val existing = if (!raw.isNullOrBlank()) JSONArray(raw) else JSONArray()
            val updated = JSONArray()
            for (i in 0 until existing.length()) {
                val obj = existing.optJSONObject(i) ?: continue
                val digits = obj.optString("phoneNumber", "").replace("[^0-9]".toRegex(), "")
                val key = if (digits.length >= 10) digits.takeLast(10) else digits
                if (key != phoneToSave) {
                    updated.put(obj)
                }
            }
            updated.put(JSONObject().apply {
                put("phoneNumber", phoneToSave)
                put("assignedTo", userId)
                put("leadStatusId", "")
                put("callStartTimestamp", System.currentTimeMillis())
                put("leadCreated", leadCreated)
            })
            prefs.edit().putString("flutter.pending_overlay_quick_invites", updated.toString()).apply()
        } catch (e: Exception) {
            Log.w(TAG, "Failed to persist native pending invite", e)
        }
    }

    private fun removeNativePendingInvite(
        prefs: android.content.SharedPreferences,
        phoneToSave: String
    ) {
        try {
            val raw = prefs.getString("flutter.pending_overlay_quick_invites", null) ?: return
            val existing = JSONArray(raw)
            val updated = JSONArray()
            for (i in 0 until existing.length()) {
                val obj = existing.optJSONObject(i) ?: continue
                val digits = obj.optString("phoneNumber", "").replace("[^0-9]".toRegex(), "")
                val key = if (digits.length >= 10) digits.takeLast(10) else digits
                if (key != phoneToSave) {
                    updated.put(obj)
                }
            }
            if (updated.length() == 0) {
                prefs.edit().remove("flutter.pending_overlay_quick_invites").apply()
            } else {
                prefs.edit().putString("flutter.pending_overlay_quick_invites", updated.toString()).apply()
            }
        } catch (e: Exception) {
            Log.w(TAG, "Failed to remove native pending invite", e)
        }
    }

    private fun extractLeadIdFromJson(bodyStr: String): String {
        if (bodyStr.isBlank()) return ""
        return try {
            val json = JSONObject(bodyStr)
            val data = json.optJSONObject("data")
            listOf(
                data?.optString("leadId", "").orEmpty(),
                data?.optString("id", "").orEmpty(),
                json.optString("leadId", ""),
                json.optString("id", "")
            ).firstOrNull { it.isNotBlank() && !it.equals("null", ignoreCase = true) }?.trim().orEmpty()
        } catch (_: Exception) {
            ""
        }
    }

    private fun performNativeQuickInvite(context: Context, phoneNumber: String) {
        Thread {
            val cleanDigits = phoneNumber.replace("[^0-9]".toRegex(), "")
            val phoneToSave = if (cleanDigits.length >= 10) cleanDigits.takeLast(10) else cleanDigits
            val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val token = (prefs.getString("flutter.token", null)
                ?: prefs.getString("flutter.oauth_access_token", null)
                ?: "").trim()
            val userId = (prefs.getString("flutter.userId", "") ?: "").trim()
            val tenantId = (prefs.getString("flutter.organizationId", null)
                ?: prefs.getString("flutter.tenantId", null)
                ?: "").trim()
            val leadsBase = (prefs.getString("flutter.overlay_leads_base_url", null) ?: "")
                .trim()
                .ifEmpty { "https://qa.69-46-84-35.sslip.io/api/crm/lead-service" }
                .trimEnd('/')

            if (token.isEmpty()) {
                mainHandler.post {
                    isQuickAdding = false
                    updateLeadInfo(
                        phoneNumber = phoneNumber,
                        leadName = "Unknown Lead",
                        leadId = "",
                        isExisting = false,
                        badgeMessage = "ADD FAILED - RETRY"
                    )
                    android.widget.Toast.makeText(context, "Please sign in to CRM first", android.widget.Toast.LENGTH_SHORT).show()
                }
                return@Thread
            }

            upsertNativePendingInvite(prefs, phoneToSave, userId, leadCreated = false)

            var conn: HttpURLConnection? = null
            try {
                val url = URL("$leadsBase/leads/quick-invite")
                conn = (url.openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 20000
                    readTimeout = 25000
                    doOutput = true
                    setRequestProperty("Content-Type", "application/json; charset=UTF-8")
                    setRequestProperty("Accept", "application/json")
                    setRequestProperty("Authorization", "Bearer $token")
                    if (tenantId.isNotEmpty()) setRequestProperty("X-Tenant-ID", tenantId)
                }

                val defaultStatusId = (prefs.getString("flutter.default_lead_status_id", "") ?: "").trim()
                val jsonPayload = JSONObject().apply {
                    put("phone", phoneToSave)
                    put("mobile", phoneToSave)
                    put("mobileNumber", phoneToSave)
                    put("firstName", "quick call user")
                    put("name", "quick call user")
                    if (userId.isNotBlank()) {
                        put("assignedTo", userId)
                        put("ownerUserId", userId)
                    }
                    if (defaultStatusId.isNotBlank()) {
                        put("leadStatusId", defaultStatusId)
                        put("statusId", defaultStatusId)
                    }
                }

                OutputStreamWriter(conn.outputStream, "UTF-8").use { writer ->
                    writer.write(jsonPayload.toString())
                    writer.flush()
                }

                val responseCode = conn.responseCode
                val bodyStr = try {
                    val stream = if (responseCode in 200..299) conn.inputStream else conn.errorStream
                    stream?.bufferedReader()?.use { it.readText() }.orEmpty()
                } catch (_: Exception) {
                    ""
                }
                Log.d(TAG, "performNativeQuickInvite: responseCode=$responseCode")

                val lowerBody = bodyStr.lowercase()
                val isAlreadyExists = responseCode == 409 ||
                    lowerBody.contains("already") ||
                    lowerBody.contains("duplicate") ||
                    lowerBody.contains("unique")

                if (responseCode in 200..204 || isAlreadyExists) {
                    val extractedId = extractLeadIdFromJson(bodyStr)
                    if (extractedId.isNotEmpty()) {
                        prefs.edit()
                            .putString("flutter.pending_lead_call_id", extractedId)
                            .putString("flutter.pending_lead_phone", phoneToSave)
                            .putLong("flutter.pending_lead_time", System.currentTimeMillis())
                            .apply()
                        removeNativePendingInvite(prefs, phoneToSave)
                    } else {
                        upsertNativePendingInvite(prefs, phoneToSave, userId, leadCreated = true)
                    }

                    mainHandler.post {
                        updateLeadInfo(
                            phoneNumber = phoneNumber,
                            leadName = "quick call user",
                            leadId = extractedId,
                            isExisting = true,
                            badgeMessage = "LEAD ALREADY EXISTS",
                            assignedToName = "You",
                            isAssignedToOther = false,
                            isAssignedToMe = true
                        )
                        android.widget.Toast.makeText(context, "Lead invited successfully", android.widget.Toast.LENGTH_SHORT).show()
                    }
                } else if (responseCode == 401) {
                    // Token likely expired while backgrounded — keep queued so Flutter refreshes & syncs
                    Log.w(TAG, "performNativeQuickInvite: 401 unauthorized; keeping queued for Flutter sync")
                    mainHandler.post {
                        updateLeadInfo(
                            phoneNumber = phoneNumber,
                            leadName = "Unknown Caller",
                            leadId = "",
                            isExisting = false,
                            badgeMessage = "QUEUED - WILL SYNC"
                        )
                        android.widget.Toast.makeText(context, "Session expired — queued to sync when app opens", android.widget.Toast.LENGTH_SHORT).show()
                    }
                } else if (responseCode in 400..499 && responseCode != 408 && responseCode != 429) {
                    Log.w(TAG, "performNativeQuickInvite rejected ($responseCode): $bodyStr")
                    removeNativePendingInvite(prefs, phoneToSave)
                    mainHandler.post {
                        updateLeadInfo(
                            phoneNumber = phoneNumber,
                            leadName = "Unknown Lead",
                            leadId = "",
                            isExisting = false,
                            badgeMessage = "ADD FAILED - RETRY"
                        )
                        android.widget.Toast.makeText(context, "Failed to invite lead ($responseCode)", android.widget.Toast.LENGTH_SHORT).show()
                    }
                } else {
                    mainHandler.post {
                        updateLeadInfo(
                            phoneNumber = phoneNumber,
                            leadName = "Unknown Caller",
                            leadId = "",
                            isExisting = false,
                            badgeMessage = "QUEUED - WILL SYNC"
                        )
                        android.widget.Toast.makeText(context, "Slow network: Call & lead queued for auto-sync", android.widget.Toast.LENGTH_SHORT).show()
                    }
                }
            } catch (e: Exception) {
                Log.e(TAG, "Error in performNativeQuickInvite (keeping queued for auto-sync)", e)
                mainHandler.post {
                    updateLeadInfo(
                        phoneNumber = phoneNumber,
                        leadName = "Unknown Caller",
                        leadId = "",
                        isExisting = false,
                        badgeMessage = "QUEUED - WILL SYNC"
                    )
                    android.widget.Toast.makeText(context, "Slow network: Call & lead queued for auto-sync", android.widget.Toast.LENGTH_SHORT).show()
                }
            } finally {
                conn?.disconnect()
            }
        }.start()
    }

    private fun openAppWithAction(context: Context, action: String, phoneNumber: String, leadId: String = "") {
        val appIntent = Intent(context, MainActivity::class.java).apply {
            this.action = action
            putExtra("EXTRA_PHONE_NUMBER", phoneNumber)
            putExtra("EXTRA_LEAD_ID", leadId)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        context.startActivity(appIntent)
        dismissAndReset()
    }

    private fun resolveContactName(context: Context, phoneNumber: String): String {
        if (phoneNumber.isBlank()) return ""
        return try {
            val uri = Uri.withAppendedPath(
                ContactsContract.PhoneLookup.CONTENT_FILTER_URI,
                Uri.encode(phoneNumber)
            )
            val projection = arrayOf(ContactsContract.PhoneLookup.DISPLAY_NAME)
            context.contentResolver.query(uri, projection, null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    cursor.getString(0) ?: ""
                } else ""
            } ?: ""
        } catch (_: Exception) {
            ""
        }
    }

    private fun hideInternal() {
        val view = floatingView
        val wm = windowManager
        if (view != null && wm != null) {
            try {
                wm.removeView(view)
            } catch (e: Exception) {
                e.printStackTrace()
            }
        }
        floatingView = null
        windowManager = null
        layoutParams = null
        isShowing = false
        isQuickAdding = false
        currentPhoneNumber = ""
        currentLeadId = ""
        currentLeadName = ""
        isCurrentLeadExisting = false
        currentBadgeMessage = ""
        currentAssignedToName = ""
        isAssignedToOther = false
        isAssignedToMe = false
    }
}
