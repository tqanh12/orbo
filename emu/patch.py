# test build only: every https host is answered by the server on the runner, a saved session is there from the start
import re
R='android/app/src/main/java/app/orbo/android/'
def sub(f,a,b):
    s=open(f).read(); assert a in s,(f,a); open(f,'w').write(s.replace(a,b,1))
sub(R+'Net.kt','object Net {','''val testHost = Interceptor { c -> val r = c.request(); val u = r.url
    c.proceed(if (u.isHttps) r.newBuilder().url("http://10.0.2.2:5400/x/${u.host}${u.encodedPath}" + (u.encodedQuery?.let { "?$it" } ?: "")).build() else r) }
object Net {''')
sub(R+'Net.kt','OkHttpClient.Builder()','OkHttpClient.Builder().addInterceptor(testHost)')
sub(R+'UI.kt','okhttp3.OkHttpClient.Builder()','okhttp3.OkHttpClient.Builder().addInterceptor(testHost)')
sub(R+'Backend.kt','    fun secureGet(k: String)','    fun seed() { if (secureGet("sb.refresh") == null) securePut("sb.refresh", "r") }\n    fun secureGet(k: String)')
sub(R+'App.kt','    suspend fun boot() {','    suspend fun boot() {\n        Backend.seed()')
f='android/app/src/main/res/xml/network_security_config.xml'
sub(f,'<domain includeSubdomains="false">127.0.0.1</domain>','<domain includeSubdomains="false">127.0.0.1</domain><domain includeSubdomains="false">10.0.2.2</domain>')
g='android/app/build.gradle.kts'
sub(g,'listOf("arm64-v8a", "armeabi-v7a")','listOf("x86", "x86_64", "arm64-v8a", "armeabi-v7a")')
sub(g,'debug { signingConfig = signingConfigs.findByName("orbo") }','debug { signingConfig = signingConfigs.getByName("debug") }')
