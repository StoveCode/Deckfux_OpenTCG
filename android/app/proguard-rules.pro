# Die App nutzt nur die lateinische Texterkennung. Das ML-Kit-Plugin verweist
# auch auf die Modelle anderer Schriften, die nicht eingebunden sind.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**
