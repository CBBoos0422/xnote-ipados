package com.xnotes.format

import org.json.JSONArray
import org.json.JSONObject
import java.math.BigDecimal

/** Android's JSONObject API lacks the desktop library's similar() extension. */
internal fun equivalentFormatJSON(expected: Any?, actual: Any?): Boolean = normalizedFormatJSON(expected) == normalizedFormatJSON(actual)

private fun normalizedFormatJSON(value: Any?): Any? = when {
    value == null || value == JSONObject.NULL -> null
    value is JSONObject -> value.keys().asSequence().sorted().associateWith { normalizedFormatJSON(value.get(it)) }
    value is JSONArray -> (0 until value.length()).map { normalizedFormatJSON(value.get(it)) }
    value is Number -> BigDecimal(value.toString()).stripTrailingZeros()
    else -> value
}
