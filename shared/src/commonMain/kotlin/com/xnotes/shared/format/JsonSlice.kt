package com.xnotes.shared.format

/** 不把未知字段转成 Double 或 Map 后重写；切片引用原文，保留未来版本的数据。 */
internal class JsonSlice private constructor(private val source: String, private val start: Int, private val end: Int) {
    val raw: String get() = source.substring(start, end)
    private val kind get() = source[start]

    fun fields(): LinkedHashMap<String, JsonSlice> {
        require(kind == '{') { "Expected JSON object" }
        val scanner = Scanner(source, start + 1, end)
        val result = linkedMapOf<String, JsonSlice>()
        scanner.space()
        if (scanner.take('}')) return result
        do {
            scanner.space()
            val key = scanner.string()
            scanner.space(); scanner.expect(':'); scanner.space()
            val at = scanner.position
            scanner.value(0)
            require(result.put(key, JsonSlice(source, at, scanner.position)) == null) { "Duplicate JSON key: $key" }
            scanner.space()
        } while (scanner.take(','))
        scanner.expect('}')
        return result
    }

    fun visitArray(visit: (JsonSlice) -> Unit) {
        require(kind == '[') { "Expected JSON array" }
        val scanner = Scanner(source, start + 1, end)
        scanner.space()
        if (scanner.take(']')) return
        do {
            scanner.space()
            val at = scanner.position
            scanner.value(0)
            visit(JsonSlice(source, at, scanner.position))
            scanner.space()
        } while (scanner.take(','))
        scanner.expect(']')
    }
    fun elements(): List<JsonSlice> = buildList { visitArray { add(it) } }
    fun string(): String = Scanner(source, start, end).string()
    fun number(): Double = raw.toDouble().also { require(it.isFinite()) { "Non-finite model number" } }
    fun integer(): Int = number().let { require(it >= Int.MIN_VALUE && it <= Int.MAX_VALUE && it == it.toInt().toDouble()); it.toInt() }
    fun boolean(): Boolean = when (raw) { "true" -> true; "false" -> false; else -> error("Expected boolean") }
    fun isNull() = raw == "null"
    fun with(name: String, value: JsonSlice): JsonSlice = objectOf(fields().apply { put(name, value) })

    companion object {
        fun parse(text: String): JsonSlice {
            val scanner = Scanner(text, 0, text.length)
            scanner.space()
            val start = scanner.position
            scanner.value(0)
            val end = scanner.position
            scanner.space()
            require(scanner.position == text.length) { "Trailing JSON data" }
            return JsonSlice(text, start, end)
        }
        fun text(value: String): JsonSlice = parse(quote(value))
        fun number(value: Double): JsonSlice { require(value.isFinite()); return parse(value.toString()) }
        fun arrayOf(values: List<JsonSlice>): JsonSlice = parse(values.joinToString(",", "[", "]") { it.raw })
        fun objectOf(values: Map<String, JsonSlice>): JsonSlice = parse(values.entries.joinToString(",", "{", "}") { quote(it.key) + ":" + it.value.raw })
        private fun quote(value: String) = buildString {
            append('"')
            for (c in value) when (c) {
                '"', '\\' -> { append('\\'); append(c) }
                else -> if (c.code < 32) append("\\u" + c.code.toString(16).padStart(4, '0')) else append(c)
            }
            append('"')
        }
    }

    private class Scanner(private val text: String, var position: Int, private val end: Int) {
        private fun current(): Char { require(position < end) { "Unexpected end of JSON" }; return text[position] }
        fun space() { while (position < end && text[position] in " \t\r\n") position++ }
        fun take(c: Char): Boolean = (position < end && text[position] == c).also { if (it) position++ }
        fun expect(c: Char) { require(take(c)) { "Expected '$c' at $position" } }
        fun string(): String {
            expect('"')
            return buildString {
                while (true) {
                    val c = current(); position++
                    if (c == '"') break
                    require(c.code >= 32) { "Unescaped control character" }
                    if (c != '\\') { append(c); continue }
                    val escaped = current(); position++
                    append(when (escaped) {
                        '"', '\\', '/' -> escaped
                        'b' -> '\b'; 'f' -> '\u000c'; 'n' -> '\n'; 'r' -> '\r'; 't' -> '\t'
                        'u' -> {
                            require(position + 4 <= end)
                            val code = text.substring(position, position + 4).toIntOrNull(16) ?: error("Invalid Unicode escape")
                            require(text.substring(position, position + 4).all { it in "0123456789abcdefABCDEF" })
                            position += 4; code.toChar()
                        }
                        else -> error("Invalid JSON escape")
                    })
                }
            }
        }
        fun value(depth: Int) {
            require(depth <= 128) { "JSON nesting exceeds supported depth" }
            space()
            when (current()) {
                '{' -> {
                    position++; space()
                    if (take('}')) return
                    val keys = mutableSetOf<String>()
                    do {
                        space(); require(keys.add(string())) { "Duplicate JSON key" }
                        space(); expect(':'); value(depth + 1); space()
                    } while (take(','))
                    expect('}')
                }
                '[' -> {
                    position++; space()
                    if (take(']')) return
                    do { value(depth + 1); space() } while (take(','))
                    expect(']')
                }
                '"' -> string()
                't' -> literal("true")
                'f' -> literal("false")
                'n' -> literal("null")
                else -> number()
            }
        }
        private fun literal(value: String) {
            require(position + value.length <= end && text.regionMatches(position, value, 0, value.length)) { "Invalid JSON literal" }
            position += value.length
        }
        private fun digits() {
            val start = position
            while (position < end && text[position] in '0'..'9') position++
            require(position > start) { "Expected JSON digits" }
        }
        private fun number() {
            take('-')
            if (!take('0')) { require(current() in '1'..'9') { "Invalid JSON number" }; digits() }
            if (take('.')) digits()
            if (take('e') || take('E')) { if (!take('+')) take('-'); digits() }
        }
    }
}
