package com.nextlevelbuilder.dewee.more

import java.math.BigDecimal
import java.math.RoundingMode
import java.text.NumberFormat
import java.time.Instant
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Currency
import java.util.Locale

/** Costs are often a fraction of a cent, so a small amount keeps enough digits not to read as zero. */
fun formatMoney(amount: Double, currencyCode: String, locale: Locale): String {
    val value = if (amount.isFinite()) BigDecimal(amount) else BigDecimal.ZERO
    return formatMoney(value, currencyCode, locale)
}

/** A limit or use the server counts in millionths of a US dollar. */
fun formatMicros(micros: Long, locale: Locale): String = formatMoney(BigDecimal.valueOf(micros, 6), "USD", locale)

private fun formatMoney(amount: BigDecimal, currencyCode: String, locale: Locale): String {
    val digits = if (amount.signum() != 0 && amount.abs() < SMALL) 4 else 2
    val rounded = amount.setScale(digits, RoundingMode.HALF_UP)
    val format = try {
        NumberFormat.getCurrencyInstance(locale).apply { currency = Currency.getInstance(currencyCode) }
    } catch (_: IllegalArgumentException) {
        // A code this device does not know is written out rather than shown as another currency.
        return "${NumberFormat.getNumberInstance(locale).apply { minimumFractionDigits = digits }.format(rounded)} $currencyCode".trim()
    }
    format.minimumFractionDigits = digits
    format.maximumFractionDigits = digits
    return format.format(rounded)
}

private val SMALL = BigDecimal("0.10")

fun formatCount(count: Long, locale: Locale): String = NumberFormat.getIntegerInstance(locale).format(count)

/** A moment in the device's own time zone. */
fun formatMoment(at: Instant, locale: Locale, zone: ZoneId = ZoneId.systemDefault()): String =
    DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT).withLocale(locale).withZone(zone).format(at)

/** A moment in UTC, for windows and periods the server keeps in UTC. The caller says so beside it. */
fun formatUtc(at: Instant, locale: Locale): String = formatMoment(at, locale, ZoneOffset.UTC)
