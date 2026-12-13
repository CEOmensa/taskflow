# ---------------------------------------------------------------------------
# v2.19 本地推理：JNI 回调不能被 R8 改名
#
# Flutter 的 Gradle 插件对 release 构建默认开启 minify（isMinifyEnabled = true），
# 并且已经会把本文件加进 proguardFiles —— 所以这里的规则不需要在 build.gradle
# 里再引用一次。
#
# 为什么必须加：JNI 是用 **名字 + 签名** 找方法的
#     GetMethodID(cls, "onToken", "([B)V")
# R8 把 onToken 改名成 a 之后，查找返回 null。表现极具迷惑性：
# 生成正常结束、token 计数正确、但文本永远是空的——看起来像"模型不输出"，
# 实际是桥断了。这一条是实测踩出来的，不是预判。
# ---------------------------------------------------------------------------

# 回调接口本身与实现类的方法名都要留住。
-keep interface cn.edu.cumt.taskflow.TokenSink { *; }
-keep class * implements cn.edu.cumt.taskflow.TokenSink {
    public void onToken(byte[]);
}

# 原生方法名决定 JNI 导出符号（Java_cn_edu_cumt_taskflow_LocalLlmBridge_nativeLoad），
# 改名会直接 UnsatisfiedLinkError。默认规则通常覆盖 native 方法，这里写死一份，
# 免得将来换 AGP 默认规则时悄悄失效。
-keepclasseswithmembernames class * {
    native <methods>;
}

# 桥对象本身也留着，方便按类名排查（体积可以忽略）。
-keep class cn.edu.cumt.taskflow.LocalLlmBridge { *; }
