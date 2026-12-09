package com.uhg0.ar_flutter_plugin_2

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import ai.onnxruntime.TensorInfo
import android.media.Image
import java.nio.FloatBuffer
import kotlin.math.max
import kotlin.math.min

/**
 * Door / window detector: YOLOv8n trained on Open Images V7, exported to ONNX
 * and trimmed to 6 output rows: cx, cy, w, h, door score, window score.
 * Runs on the phone CPU with ONNX Runtime.
 */
class DoorWindowDetector(modelBytes: ByteArray) {
    data class Det(val cls: Int, val score: Float, val l: Float, val t: Float, val r: Float, val b: Float)

    private val env = OrtEnvironment.getEnvironment()
    private val session: OrtSession
    private val inputName: String
    val inputSize: Int

    init {
        val opts = OrtSession.SessionOptions().apply {
            setIntraOpNumThreads(4)
            setOptimizationLevel(OrtSession.SessionOptions.OptLevel.ALL_OPT)
        }
        session = env.createSession(modelBytes, opts)
        inputName = session.inputNames.first()
        val shape = (session.inputInfo[inputName]!!.info as TensorInfo).shape
        inputSize = shape[2].toInt()
    }

    fun close() {
        session.close()
    }

    /** Detect on an upright ARGB image of size w x h. Boxes are in that image's pixels. */
    fun detect(argb: IntArray, w: Int, h: Int, threshold: Float): List<Det> {
        val s = inputSize
        val scale = min(s.toFloat() / w, s.toFloat() / h)
        val nw = (w * scale).toInt()
        val nh = (h * scale).toInt()
        val padX = (s - nw) / 2
        val padY = (s - nh) / 2

        val plane = s * s
        val data = FloatArray(3 * plane) { 114f / 255f }
        for (y in 0 until nh) {
            val sy = min(h - 1, (y / scale).toInt())
            for (x in 0 until nw) {
                val sx = min(w - 1, (x / scale).toInt())
                val p = argb[sy * w + sx]
                val i = (y + padY) * s + (x + padX)
                data[i] = ((p shr 16) and 0xff) / 255f
                data[plane + i] = ((p shr 8) and 0xff) / 255f
                data[2 * plane + i] = (p and 0xff) / 255f
            }
        }

        val input = OnnxTensor.createTensor(env, FloatBuffer.wrap(data), longArrayOf(1, 3, s.toLong(), s.toLong()))
        val dets = mutableListOf<Det>()
        input.use {
            session.run(mapOf(inputName to input)).use { out ->
                val t = out[0] as OnnxTensor
                val shape = t.info.shape // [1, 6, N]
                val n = shape[2].toInt()
                val buf = t.floatBuffer
                val arr = FloatArray(buf.remaining())
                buf.get(arr)
                for (i in 0 until n) {
                    val door = arr[4 * n + i]
                    val win = arr[5 * n + i]
                    val cls = if (door >= win) 0 else 1
                    val score = max(door, win)
                    if (score < threshold) continue
                    val cx = arr[i]
                    val cy = arr[n + i]
                    val bw = arr[2 * n + i]
                    val bh = arr[3 * n + i]
                    dets.add(
                        Det(
                            cls, score,
                            ((cx - bw / 2 - padX) / scale).coerceIn(0f, w.toFloat()),
                            ((cy - bh / 2 - padY) / scale).coerceIn(0f, h.toFloat()),
                            ((cx + bw / 2 - padX) / scale).coerceIn(0f, w.toFloat()),
                            ((cy + bh / 2 - padY) / scale).coerceIn(0f, h.toFloat()),
                        )
                    )
                }
            }
        }
        return nms(dets, 0.5f)
    }

    private fun iou(a: Det, b: Det): Float {
        val iw = max(0f, min(a.r, b.r) - max(a.l, b.l))
        val ih = max(0f, min(a.b, b.b) - max(a.t, b.t))
        val inter = iw * ih
        val union = (a.r - a.l) * (a.b - a.t) + (b.r - b.l) * (b.b - b.t) - inter
        return if (union <= 0f) 0f else inter / union
    }

    private fun nms(dets: List<Det>, thr: Float): List<Det> {
        val sorted = dets.sortedByDescending { it.score }.toMutableList()
        val keep = mutableListOf<Det>()
        while (sorted.isNotEmpty()) {
            val d = sorted.removeAt(0)
            keep.add(d)
            sorted.removeAll { it.cls == d.cls && iou(it, d) > thr }
            if (keep.size >= 10) break
        }
        return keep
    }

    companion object {
        /** Raw copy of a YUV_420_888 camera image (fast, so the image can be closed at once). */
        class Yuv(
            val y: ByteArray, val u: ByteArray, val v: ByteArray,
            val w: Int, val h: Int, val yRow: Int, val uvRow: Int, val uvPix: Int,
        )

        fun copyYuv(img: Image): Yuv {
            fun bytes(i: Int): ByteArray {
                val b = img.planes[i].buffer
                b.rewind()
                return ByteArray(b.remaining()).also { b.get(it) }
            }
            return Yuv(
                bytes(0), bytes(1), bytes(2), img.width, img.height,
                img.planes[0].rowStride, img.planes[1].rowStride, img.planes[1].pixelStride,
            )
        }

        /** YUV -> ARGB, rotated clockwise by [rotation] (0/90/180/270). */
        fun yuvToArgbRotated(src: Yuv, rotation: Int): Triple<IntArray, Int, Int> {
            val w = src.w
            val h = src.h
            val (ow, oh) = if (rotation == 90 || rotation == 270) h to w else w to h
            val out = IntArray(ow * oh)
            for (y in 0 until h) {
                for (x in 0 until w) {
                    val yy = (src.y[y * src.yRow + x].toInt() and 0xff) - 16
                    val uvi = (y / 2) * src.uvRow + (x / 2) * src.uvPix
                    val u = (src.u[min(uvi, src.u.size - 1)].toInt() and 0xff) - 128
                    val v = (src.v[min(uvi, src.v.size - 1)].toInt() and 0xff) - 128
                    val c = 1.164f * max(0, yy)
                    val r = (c + 1.596f * v).toInt().coerceIn(0, 255)
                    val g = (c - 0.392f * u - 0.813f * v).toInt().coerceIn(0, 255)
                    val b = (c + 2.017f * u).toInt().coerceIn(0, 255)
                    val nx: Int
                    val ny: Int
                    when (rotation) {
                        90 -> { nx = h - 1 - y; ny = x }
                        180 -> { nx = w - 1 - x; ny = h - 1 - y }
                        270 -> { nx = y; ny = w - 1 - x }
                        else -> { nx = x; ny = y }
                    }
                    out[ny * ow + nx] = (0xff shl 24) or (r shl 16) or (g shl 8) or b
                }
            }
            return Triple(out, ow, oh)
        }

        /** Point in the rotated (upright) image -> original camera image pixels. */
        fun unrotate(x: Float, y: Float, rotation: Int, w: Int, h: Int): Pair<Float, Float> = when (rotation) {
            90 -> y to (h - 1 - x)
            180 -> (w - 1 - x) to (h - 1 - y)
            270 -> (w - 1 - y) to x
            else -> x to y
        }
    }
}
