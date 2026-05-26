package com.twingl.onda.twingl_onda

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import org.json.JSONObject
import org.tensorflow.lite.Interpreter

class MainActivity : FlutterActivity() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.twingl.onda/on_device_ai",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getEnvironmentReport" -> {
                    try {
                        result.success(buildEnvironmentReport(applicationContext))
                    } catch (e: Exception) {
                        result.success(
                            JSONObject()
                                .put("platform", "android")
                                .put("error", e.javaClass.simpleName)
                                .put("message", e.message ?: "")
                                .toString(),
                        )
                    }
                }
                "nanoGenerateContent" -> {
                    val prompt = (call.arguments as? Map<*, *>)?.get("prompt") as? String
                    if (prompt.isNullOrBlank()) {
                        result.error("BAD_ARGS", "prompt (non-empty string) is required", null)
                        return@setMethodCallHandler
                    }
                    scope.launch {
                        val out =
                            try {
                                GeminiNanoBridge.generate(applicationContext, prompt)
                            } catch (e: Exception) {
                                "[[nano_error]] ${e.javaClass.simpleName}: ${e.message}"
                            }
                        result.success(out)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        GeminiNanoBridge.close()
        scope.cancel()
        super.onDestroy()
    }

    private fun buildEnvironmentReport(ctx: Context): String {
        val root = JSONObject()
        root.put("platform", "android")
        root.put("apiLevel", Build.VERSION.SDK_INT)
        root.put("manufacturer", Build.MANUFACTURER)
        root.put("model", Build.MODEL)

        root.put(
            "tensorflowLite",
            JSONObject().apply {
                put("mavenArtifact", "org.tensorflow:tensorflow-lite")
                put("interpreterClass", classLoadStatus("org.tensorflow.lite.Interpreter"))
                put("sampleInterpreterFromAssets", sampleInterpreterStatus(ctx))
            },
        )

        root.put(
            "geminiNano",
            JSONObject().apply {
                put("integration", "ML Kit GenAI Prompt API → Android AICore → Gemini Nano")
                put("mavenArtifact", "com.google.mlkit:genai-prompt")
                put(
                    "documentation",
                    "https://developer.android.com/ai/gemini-nano",
                )
                put(
                    "aicorePackageInstalled",
                    isPackageInstalled(ctx, "com.google.android.aicore"),
                )
                put(
                    "note",
                    "Supported devices only; requires locked bootloader and AICore ready. See ML Kit GenAI device list.",
                )
            },
        )

        root.put(
            "mediapipe",
            JSONObject().apply {
                put("status", "dependency_not_linked_in_gradle")
                put(
                    "hint",
                    "Uncomment a com.google.mediapipe:tasks-* dependency in android/app/build.gradle.kts, then call MediaPipe Tasks APIs from Kotlin.",
                )
            },
        )

        return root.toString()
    }

    private fun classLoadStatus(className: String): String =
        try {
            Class.forName(className)
            "loadable"
        } catch (_: Throwable) {
            "not_found"
        }

    private fun sampleInterpreterStatus(ctx: Context): JSONObject {
        val out = JSONObject()
        return try {
            ctx.assets.open("model.tflite").use { stream ->
                val bytes = stream.readBytes()
                val buffer = ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder())
                buffer.put(bytes)
                buffer.rewind()
                val interpreter = Interpreter(buffer)
                try {
                    out.put("loaded", true)
                    out.put("byteSize", bytes.size)
                    out.put("inputTensorCount", interpreter.inputTensorCount)
                    out.put("outputTensorCount", interpreter.outputTensorCount)
                } finally {
                    interpreter.close()
                }
            }
            out
        } catch (_: Exception) {
            out.put("loaded", false)
            out.put(
                "hint",
                "Add android/app/src/main/assets/model.tflite to exercise the TensorFlow Lite Interpreter on device.",
            )
            out
        }
    }

    private fun isPackageInstalled(ctx: Context, packageName: String): Boolean =
        try {
            @Suppress("DEPRECATION")
            ctx.packageManager.getPackageInfo(packageName, 0)
            true
        } catch (_: PackageManager.NameNotFoundException) {
            false
        }
}
