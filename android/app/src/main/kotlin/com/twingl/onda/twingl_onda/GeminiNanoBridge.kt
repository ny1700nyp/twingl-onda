package com.twingl.onda.twingl_onda

import android.content.Context
import android.util.Log
import com.google.mlkit.genai.common.DownloadStatus
import com.google.mlkit.genai.common.FeatureStatus
import com.google.mlkit.genai.prompt.Generation
import com.google.mlkit.genai.prompt.GenerativeModel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/**
 * ML Kit GenAI Prompt API → AICore / Gemini Nano.
 *
 * 구현은 **TwinglRoad** (`drivingguide`, `com.twingl.road`)의 [AndroidLocalLLMService]와
 * 동일한 전제를 따릅니다: IO 디스패처, 싱글톤 [GenerativeModel], 긴 다운로드 대기,
 * [warmup], 응답은 `candidates.firstOrNull()?.text` 우선.
 */
object GeminiNanoBridge {
    private const val TAG = "TwinglOndaGenAI"

    private const val DOWNLOAD_TIMEOUT_MS = 600_000L
    private const val DOWNLOAD_OR_READY_WAIT_MS = 600_000L
    private const val POLL_MS = 750L
    private const val BASE_RETRY_MS = 2_000L
    private const val MAX_ENSURE_ATTEMPTS = 12
    private const val MAX_GENERATE_ATTEMPTS = 6

    @Volatile
    private var generativeModel: GenerativeModel? = null

    fun close() {
        generativeModel?.close()
        generativeModel = null
    }

    private fun model(): GenerativeModel {
        generativeModel?.let { return it }
        return Generation.getClient().also { generativeModel = it }
    }

    /**
     * @param appContext Road와 동일하게 전달받되, 현재 SDK는 [Generation.getClient] 무인자 사용.
     */
    suspend fun generate(@Suppress("UNUSED_PARAMETER") appContext: Context, userPrompt: String): String =
        withContext(Dispatchers.IO) {
            if (!ensureAvailable(downloadIfNeeded = true)) {
                throw IllegalStateException(
                    "Gemini Nano not available after ensureAvailable (see log tag $TAG).",
                )
            }
            runCatching { model().warmup() }
            generateWithBackoff(userPrompt)
        }

    private suspend fun generateWithBackoff(userPrompt: String): String {
        repeat(MAX_GENERATE_ATTEMPTS) { attempt ->
            try {
                val response = model().generateContent(userPrompt)
                val text =
                    runCatching {
                        response.candidates.firstOrNull()?.text?.trim()
                    }.getOrNull()
                if (!text.isNullOrEmpty()) return text
                // 폴백: SDK 버전에 따라 상이할 수 있음
                return extractTextFallback(response)
            } catch (e: Exception) {
                if (!shouldRetryGenerate(e) || attempt == MAX_GENERATE_ATTEMPTS - 1) throw e
                delay((400L shl attempt).coerceAtMost(10_000L))
            }
        }
        throw IllegalStateException("generateWithBackoff exhausted")
    }

    private fun shouldRetryGenerate(e: Exception): Boolean {
        val msg = "${e.javaClass.simpleName} ${e.message}".lowercase()
        return msg.contains("busy") ||
            msg.contains("unavailable") ||
            msg.contains("resource_exhausted") ||
            msg.contains("try again") ||
            msg.contains("deadline") ||
            msg.contains("timeout")
    }

    private fun extractTextFallback(response: Any?): String {
        if (response == null) return ""
        val getText =
            response.javaClass.methods.firstOrNull {
                it.name == "getText" && it.parameterCount == 0
            }
        if (getText != null) {
            val v = getText.invoke(response)
            if (v is CharSequence && v.isNotEmpty()) return v.toString()
        }
        return response.toString()
    }

    /**
     * TwinglRoad와 동일: 짧은 UNAVAILABLE/DOWNLOADING 구간 + 긴 Nano 다운로드(최대 10분).
     */
    private suspend fun ensureAvailable(downloadIfNeeded: Boolean): Boolean {
        val m = model()
        repeat(MAX_ENSURE_ATTEMPTS) { attempt ->
            val status: Int? = runCatching { m.checkStatus() }.getOrNull()
            Log.d(TAG, "checkStatus=${statusLabel(status)} attempt=${attempt + 1}/$MAX_ENSURE_ATTEMPTS")

            when (status) {
                FeatureStatus.AVAILABLE -> return true
                FeatureStatus.DOWNLOADABLE -> {
                    if (!downloadIfNeeded) return false
                    if (!runDownloadToCompletion(m)) {
                        delay(retryBackoffMs(attempt))
                        return@repeat
                    }
                }
                FeatureStatus.DOWNLOADING -> {
                    if (!downloadIfNeeded) return false
                    if (!waitUntilAvailableOrDownloadable(m)) {
                        delay(retryBackoffMs(attempt))
                        return@repeat
                    }
                }
                FeatureStatus.UNAVAILABLE, null -> {
                    Log.w(TAG, "UNAVAILABLE or null — AICore may still be initializing; retrying")
                    delay(retryBackoffMs(attempt))
                }
                else -> {
                    Log.w(TAG, "Unexpected status=$status; retrying")
                    delay(retryBackoffMs(attempt))
                }
            }

            if (runCatching { m.checkStatus() }.getOrNull() == FeatureStatus.AVAILABLE) {
                return true
            }
        }
        val finalStatus = runCatching { m.checkStatus() }.getOrNull()
        Log.w(TAG, "ensureAvailable gave up; final=${statusLabel(finalStatus)}")
        return finalStatus == FeatureStatus.AVAILABLE
    }

    private suspend fun waitUntilAvailableOrDownloadable(model: GenerativeModel): Boolean {
        val deadline = System.currentTimeMillis() + DOWNLOAD_OR_READY_WAIT_MS
        while (System.currentTimeMillis() < deadline) {
            when (val s = runCatching { model.checkStatus() }.getOrNull()) {
                FeatureStatus.AVAILABLE -> return true
                FeatureStatus.DOWNLOADABLE -> return runDownloadToCompletion(model)
                FeatureStatus.UNAVAILABLE -> return false
                else -> delay(POLL_MS)
            }
        }
        return runCatching { model.checkStatus() }.getOrNull() == FeatureStatus.AVAILABLE
    }

    private suspend fun runDownloadToCompletion(model: GenerativeModel): Boolean {
        val outcome =
            withTimeoutOrNull(DOWNLOAD_TIMEOUT_MS) {
                var completed = false
                val failure =
                    runCatching {
                        model.download().collect { event ->
                            when (event) {
                                DownloadStatus.DownloadCompleted -> {
                                    completed = true
                                    Log.d(TAG, "Nano download completed")
                                }
                                is DownloadStatus.DownloadFailed -> {
                                    Log.e(TAG, "Nano download failed", event.e)
                                    throw event.e ?: IllegalStateException("DownloadFailed")
                                }
                                is DownloadStatus.DownloadProgress -> {
                                    Log.d(TAG, "Nano progress bytes=${event.totalBytesDownloaded}")
                                }
                                is DownloadStatus.DownloadStarted -> {
                                    Log.d(TAG, "Nano download started")
                                }
                            }
                        }
                    }.exceptionOrNull()

                if (failure != null) {
                    Log.e(TAG, "download() flow failed", failure)
                    false
                } else {
                    completed
                }
            }

        if (outcome != true) {
            Log.w(TAG, "Nano download did not complete (timeout=${DOWNLOAD_TIMEOUT_MS}ms or error)")
        }
        return outcome == true && runCatching { model.checkStatus() }.getOrNull() == FeatureStatus.AVAILABLE
    }

    private fun retryBackoffMs(attempt: Int): Long = BASE_RETRY_MS + attempt * 1_500L

    private fun statusLabel(status: Int?): String =
        when (status) {
            FeatureStatus.AVAILABLE -> "AVAILABLE"
            FeatureStatus.DOWNLOADABLE -> "DOWNLOADABLE"
            FeatureStatus.DOWNLOADING -> "DOWNLOADING"
            FeatureStatus.UNAVAILABLE -> "UNAVAILABLE"
            null -> "UNKNOWN"
            else -> "UNKNOWN($status)"
        }
}
