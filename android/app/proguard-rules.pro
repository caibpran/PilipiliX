-keep class com.pilipilix.AndroidHelper { public *; }
-keep class com.pilipilix.AndroidHelper$ToDart { public *; }

# jnigen 绑定的回调类型（Runnable 等）同样通过 JNI 引用，需保留类名。
-keep class com.pilipilix.AndroidHelper$* { *; }
-keep class com.pilipilix.MediaHelper { public *; }
