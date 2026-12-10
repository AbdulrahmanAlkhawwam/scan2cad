package com.uhg0.ar_flutter_plugin_2

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Finds a room corner (where two walls meet the floor) in a small grey patch
 * of the camera image around the aim ring.
 *
 * Edges (Sobel + thinning) -> straight lines (Hough) -> junctions where lines
 * end. A corner is a junction with a vertical edge going up from it (the
 * wall-wall edge) and a floor line ending there, or two floor lines meeting.
 * Lines that only cross (tiles, grids) score low.
 *
 * Pure Kotlin (no Android types) so it can be tested off the phone.
 */
object CornerFinder {
    class Result(val x: Float, val y: Float, val score: Float, val vertical: Boolean)

    private val COS = FloatArray(180) { cos(it * PI / 180).toFloat() }
    private val SIN = FloatArray(180) { sin(it * PI / 180).toFloat() }

    private class Line(val theta: Int, val rho: Float) {
        val c = COS[theta]
        val s = SIN[theta]
        val dx = -s // direction along the line
        val dy = c
        var t0 = 0
        lateinit var on: BooleanArray
        lateinit var inside: BooleanArray

        fun dist(x: Float, y: Float) = abs(c * x + s * y - rho)

        /** Share of edge pixels between t=a and t=b, or 0 if mostly off the patch. */
        fun frac(a: Float, b: Float): Float {
            var n = 0
            var hit = 0
            var all = 0
            var t = a.roundToInt()
            val e = b.roundToInt()
            while (t <= e) {
                all++
                val i = t - t0
                if (i in on.indices && inside[i]) {
                    n++
                    if (on[i]) hit++
                }
                t++
            }
            return if (n < 0.6f * all || n == 0) 0f else hit.toFloat() / n
        }
    }

    /**
     * @param gray luminance bytes, row-major, [stride] bytes per row
     * @param cx, cy the aim in image pixels (patch centre)
     * @param half patch half size in pixels
     * @param upX, upY world "up" at the aim as an image direction
     * @return the best corner in image pixels, or null
     */
    fun find(
        gray: ByteArray, width: Int, height: Int, stride: Int,
        cx: Float, cy: Float, half: Int, upX: Float, upY: Float,
        debug: ((String) -> Unit)? = null,
    ): Result? {
        val un = hypot(upX, upY)
        if (un < 1e-3f) return null
        val ux = upX / un
        val uy = upY / un
        val x0 = max(0, (cx - half).roundToInt())
        val y0 = max(0, (cy - half).roundToInt())
        val x1 = min(width, (cx + half).roundToInt())
        val y1 = min(height, (cy + half).roundToInt())
        val w = x1 - x0
        val h = y1 - y0
        if (w < 48 || h < 48) return null

        // Grey patch, blurred twice with a 3x3 box (close to a small Gaussian).
        var g = FloatArray(w * h)
        for (y in 0 until h) for (x in 0 until w) {
            g[y * w + x] = (gray[(y0 + y) * stride + x0 + x].toInt() and 0xff).toFloat()
        }
        repeat(2) { g = box3(g, w, h) }

        // Sobel.
        val mag = FloatArray(w * h)
        val ang = FloatArray(w * h)
        for (y in 1 until h - 1) for (x in 1 until w - 1) {
            val i = y * w + x
            val gx = (g[i - w + 1] + 2 * g[i + 1] + g[i + w + 1]) - (g[i - w - 1] + 2 * g[i - 1] + g[i + w - 1])
            val gy = (g[i + w - 1] + 2 * g[i + w] + g[i + w + 1]) - (g[i - w - 1] + 2 * g[i - w] + g[i - w + 1])
            mag[i] = sqrt(gx * gx + gy * gy)
            ang[i] = atan2(gy, gx)
        }
        // Threshold: strong edges only, adapted to the patch.
        val sorted = mag.copyOf().also { it.sort() }
        val thr = max(14f, sorted[(sorted.size * 0.90).toInt()])

        // Thin edges (non-maximum suppression along the gradient).
        val edge = BooleanArray(w * h)
        val pts = ArrayList<Int>()
        for (y in 2 until h - 2) for (x in 2 until w - 2) {
            val i = y * w + x
            val m = mag[i]
            if (m < thr) continue
            val a = ((ang[i] * 180 / PI + 180) % 180).toFloat()
            val (ox, oy) = when {
                a < 22.5f || a >= 157.5f -> 1 to 0
                a < 67.5f -> 1 to 1
                a < 112.5f -> 0 to 1
                else -> -1 to 1
            }
            if (m >= mag[i + oy * w + ox] && m >= mag[i - oy * w - ox]) {
                edge[i] = true
                pts.add(i)
            }
        }
        if (pts.size < 30) return null

        // Hough, each pixel votes only near its gradient direction.
        val diag = hypot(w.toFloat(), h.toFloat())
        val nR = (2 * diag).toInt() + 2
        val acc = IntArray(180 * nR)
        val hw = w / 2f
        val hh = h / 2f
        for (i in pts) {
            val xc = i % w - hw
            val yc = i / w - hh
            val phi = ((ang[i] * 180 / PI).roundToInt() % 180 + 180) % 180
            for (d in -4..4) {
                val th = (phi + d + 180) % 180
                val r = xc * COS[th] + yc * SIN[th]
                acc[th * nR + (r + diag).roundToInt()]++
            }
        }
        val minVotes = max(16, (0.14f * min(w, h)).toInt())
        val peaks = ArrayList<Triple<Int, Float, Int>>()
        for (th in 0 until 180) for (ri in 1 until nR - 1) {
            val v = acc[th * nR + ri]
            if (v < minVotes) continue
            if (v < acc[th * nR + ri - 1] || v < acc[th * nR + ri + 1]) continue
            peaks.add(Triple(th, ri - diag, v))
        }
        peaks.sortByDescending { it.third }
        val lines = ArrayList<Line>()
        for ((th, r, _) in peaks) {
            if (lines.size >= 10) break
            val same = lines.any {
                var dt = abs(it.theta - th)
                var rr = r
                if (dt > 90) {
                    dt = 180 - dt
                    rr = -r
                }
                dt <= 6 && abs(it.rho - rr) <= 8
            }
            if (!same) lines.add(Line(th, r))
        }
        if (lines.size < 2) return null
        debug?.invoke("lines " + lines.joinToString { "${it.theta}/%.0f".format(it.rho) })

        // Edge support along each line.
        val tMax = diag.toInt() + 1
        for (l in lines) {
            l.t0 = -tMax
            l.on = BooleanArray(2 * tMax + 1)
            l.inside = BooleanArray(2 * tMax + 1)
            for (k in l.on.indices) {
                val t = (k - tMax).toFloat()
                val px = l.rho * l.c + t * l.dx + hw
                val py = l.rho * l.s + t * l.dy + hh
                val ix = px.roundToInt()
                val iy = py.roundToInt()
                if (ix < 3 || iy < 3 || ix >= w - 3 || iy >= h - 3) continue
                l.inside[k] = true
                var hit = false
                for (o in -1..1) {
                    val jx = (px + o * l.c).roundToInt()
                    val jy = (py + o * l.s).roundToInt()
                    if (edge[jy * w + jx]) hit = true
                }
                l.on[k] = hit
            }
        }

        // Junction candidates: where two lines at an angle cross.
        val cands = ArrayList<Pair<Float, Float>>()
        for (i in lines.indices) for (j in i + 1 until lines.size) {
            val a = lines[i]
            val b = lines[j]
            val det = a.c * b.s - a.s * b.c
            if (abs(det) < sin(20 * PI / 180).toFloat()) continue
            val x = (a.rho * b.s - a.s * b.rho) / det
            val y = (a.c * b.rho - a.rho * b.c) / det
            if (abs(x) > hw - 6 || abs(y) > hh - 6) continue
            if (hypot(x, y) > 0.85f * min(hw, hh)) continue
            if (cands.none { hypot(it.first - x, it.second - y) < 5 }) cands.add(x to y)
        }

        val armLen = max(18f, 0.32f * min(w, h))
        val vertCos = cos(13 * PI / 180).toFloat()
        val floorCos = cos(24 * PI / 180).toFloat()
        val valid = ArrayList<Result>()
        var best: Result? = null
        var bestRank = Float.NEGATIVE_INFINITY
        for ((x, y) in cands) {
            var score = 0f
            var vertUp = false
            val floorArms = ArrayList<Pair<Float, Float>>() // arm directions ending here
            for (l in lines) {
                if (l.dist(x, y) > 3f) continue
                val tp = l.dx * x + l.dy * y
                val fPlus = l.frac(tp + 4, tp + armLen)
                val fMinus = l.frac(tp - armLen, tp - 4)
                val plus = fPlus >= 0.6f
                val minus = fMinus >= 0.6f
                val along = l.dx * ux + l.dy * uy
                if (abs(along) >= vertCos) {
                    val up = if (along > 0) plus else minus
                    val down = if (along > 0) minus else plus
                    if (up) {
                        score += 1.6f * max(fPlus, fMinus)
                        vertUp = true
                    }
                    if (down) score -= 1.2f
                } else if (abs(along) < floorCos) {
                    if (plus && minus) {
                        score += 0.25f
                    } else if (plus || minus) {
                        score += if (plus) fPlus else fMinus
                        floorArms.add(if (plus) l.dx to l.dy else -l.dx to -l.dy)
                    }
                }
            }
            // Two floor lines meeting at an angle (corner seen without its vertical edge).
            var vee = false
            for (i in floorArms.indices) for (j in i + 1 until floorArms.size) {
                val (ax, ay) = floorArms[i]
                val (bx, by) = floorArms[j]
                if (ax * bx + ay * by < cos(25 * PI / 180)) vee = true
            }
            val ok = (vertUp && floorArms.isNotEmpty()) || vee
            debug?.invoke("cand (%.0f,%.0f) s=%.2f vUp=%b arms=%d vee=%b".format(x + hw + x0, y + hh + y0, score, vertUp, floorArms.size, vee))
            if (!ok || score < 1.8f) continue
            valid.add(Result(x + hw + x0, y + hh + y0, score, vertUp))
            val rank = score - 0.8f * hypot(x, y) / min(hw, hh)
            if (rank > bestRank) {
                bestRank = rank
                best = Result(x + hw + x0, y + hh + y0, score, vertUp)
            }
        }
        // Baseboards: the strongest junction is often the top of the skirting.
        // The floor corner is the lowest junction straight below it.
        var b = best ?: return null
        while (true) {
            val below = valid.filter {
                val dx = it.x - b.x
                val dy = it.y - b.y
                val down = -(dx * ux + dy * uy)
                val side = abs(dx * uy - dy * ux)
                down > 3 && down < 0.3f * min(w, h) && side < 6
            }.maxByOrNull { -((it.x - b.x) * ux + (it.y - b.y) * uy) } ?: break
            b = Result(below.x, below.y, max(below.score, b.score), b.vertical || below.vertical)
        }
        return b
    }

    private fun box3(src: FloatArray, w: Int, h: Int): FloatArray {
        val out = src.copyOf()
        for (y in 1 until h - 1) for (x in 1 until w - 1) {
            val i = y * w + x
            out[i] = (src[i - w - 1] + src[i - w] + src[i - w + 1] + src[i - 1] + src[i] + src[i + 1] +
                src[i + w - 1] + src[i + w] + src[i + w + 1]) / 9f
        }
        return out
    }
}
