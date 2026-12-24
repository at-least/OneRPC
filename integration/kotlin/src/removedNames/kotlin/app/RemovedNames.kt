package app

import app.api.Catalog
import app.api.OneRPCMisfit
import app.api.oneRPCWhyUnread
import kotlinx.serialization.serializer

// Each name that was taken out of the generated file, called as it was written while it was there.

/** With no name of the whole, as at 0.24.0. */
fun unnamed(error: IllegalArgumentException, text: String): OneRPCMisfit =
    oneRPCWhyUnread(error, text, serializer<Catalog>())

fun named(error: IllegalArgumentException, text: String): OneRPCMisfit =
    oneRPCWhyUnread(error, text, serializer<Catalog>(), "the file catalog.json")
