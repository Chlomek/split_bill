# google_mlkit_text_recognition references the optional Chinese, Devanagari,
# Japanese and Korean recognizers. The app only reads Latin-script receipts
# and doesn't ship those packs, so R8 must not fail on their absence.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**

# google_mlkit_barcode_scanning (QR import of the IBAN): ML Kit finds its
# parts at start-up by reflection (component registrars listed in the
# manifest). With R8 renaming and removing them, the QR scan crashed with a
# NullPointerException, and keeping only part of them crashed the app at
# launch ("Unsatisfied dependency for component"). Keep all of it together.
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_** { *; }
-keep class com.google_mlkit_** { *; }
-keep class * implements com.google.firebase.components.ComponentRegistrar { <init>(); }
-keep class com.google.firebase.components.** { *; }
