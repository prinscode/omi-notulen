package nl.jos.omi_notulen

import android.Manifest
import android.content.*
import android.content.pm.PackageManager
import android.media.MediaPlayer
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.net.Uri
import androidx.core.content.FileProvider
import java.io.File
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import kotlin.concurrent.thread

class MainActivity:FlutterActivity(){
    private var player:MediaPlayer?=null
    private var playingId=""
    private val stopPlayback: () -> Unit = { releasePlayer() }
    private fun connect(){
        val perms=mutableListOf<String>()
        if(Build.VERSION.SDK_INT>=31){
            perms.add(Manifest.permission.BLUETOOTH_SCAN)
            perms.add(Manifest.permission.BLUETOOTH_CONNECT)
        }else perms.add(Manifest.permission.ACCESS_FINE_LOCATION)
        if(Build.VERSION.SDK_INT>=33)perms.add(Manifest.permission.POST_NOTIFICATIONS)
        val missing=perms.filter{checkSelfPermission(it)!=PackageManager.PERMISSION_GRANTED}
        if(missing.isNotEmpty()) requestPermissions(missing.toTypedArray(),77)
        else launchService()
    }
    private fun launchService(){
        val intent=Intent(this,Omi::class.java)
        if(Build.VERSION.SDK_INT>=26)startForegroundService(intent) else startService(intent)
    }
    override fun onRequestPermissionsResult(code:Int,permissions:Array<out String>,results:IntArray){
        super.onRequestPermissionsResult(code,permissions,results)
        if(code==77){
            if(results.isNotEmpty() && permissions.indices.all{permissions[it]==Manifest.permission.POST_NOTIFICATIONS || results[it]==PackageManager.PERMISSION_GRANTED})launchService()
            else Omi.info="Geef Bluetooth-toegang in Instellingen"
        }
    }
    private val handler=Handler(Looper.getMainLooper())
    private var clipEnd=-1
    private val stopClip=object:Runnable{
        override fun run(){
            val p=player?:return
            if(clipEnd<0 || !p.isPlaying)return
            if(p.currentPosition>=clipEnd){p.pause();clipEnd=-1}
            else handler.postDelayed(this,100)
        }
    }
    private fun shareFile(text:String,direct:Boolean){
        val dir=File(cacheDir,"transcript").apply{mkdirs()}
        dir.listFiles()?.forEach{it.delete()}
        val file=File(dir,"Transcript-${System.currentTimeMillis()}.txt")
        file.writeText(text)
        val uri=FileProvider.getUriForFile(this,"$packageName.transcript",file)
        val share=Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_STREAM,uri)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        share.clipData=ClipData.newRawUri("Transcript",uri)
        if(direct){
            share.setPackage("com.openai.chatgpt")
            if(share.resolveActivity(packageManager)!=null){startActivity(share);return}
            share.setPackage(null)
        }
        startActivity(Intent.createChooser(share,"Volledig transcript delen"))
    }
    private fun transcript(text:String,direct:Boolean):String{
        val pkg="com.openai.chatgpt"
        val copied=runCatching{
            val clip=ClipData.newPlainText("Transcript",text)
            clip.description.extras=PersistableBundle().apply{putBoolean("android.content.extra.IS_SENSITIVE",true)}
            getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
        }.isSuccess
        if(!copied){
            shareFile(text,direct)
            return "file"
        }
        if(!direct)return "copied"
        val share=Intent(Intent.ACTION_SEND).setType("text/plain").setPackage(pkg)
            .putExtra(Intent.EXTRA_TEXT,text)
        if(text.length<180000 && share.resolveActivity(packageManager)!=null &&
            runCatching {startActivity(share)}.isSuccess)return "shared"
        val launch=packageManager.getLaunchIntentForPackage(pkg)
            ?:Intent(Intent.ACTION_VIEW,Uri.parse("https://chatgpt.com/"))
        return if(runCatching{startActivity(launch)}.isSuccess)"paste" else "copied"
    }
    private fun releasePlayer(){
        handler.removeCallbacks(stopClip)
        clipEnd=-1
        player?.release()
        player=null
        playingId=""
    }
    override fun onDestroy(){
        if(Omi.beforeRecording===stopPlayback)Omi.beforeRecording=null
        releasePlayer()
        super.onDestroy()
    }
    override fun configureFlutterEngine(engine:FlutterEngine){
        super.configureFlutterEngine(engine)
        Store.init(this)
        Omi.beforeRecording=stopPlayback
        MethodChannel(engine.dartExecutor.binaryMessenger,"notulen").setMethodCallHandler{call,result->
            val id=call.argument<String>("id")?:""
            val text=call.argument<String>("text")?:""
            val ms=call.argument<Number>("ms")?.toInt()?:0
            if(call.method in listOf("health","accounts","chat","list")){
                thread{
                    try{
                        val answer=when(call.method){
                            "health"->Store.api("/health").toString()
                            "accounts","chat"->Store.api("/"+call.method,"POST",text.toByteArray()).toString()
                            else->{
                                Store.cleanup()
                                val array=JSONArray()
                                for(m in Store.all())if(m.getString("status")!="recording")
                                    array.put(m.put("audio",Store.audio(m.getString("id")).exists()))
                                array.toString()
                            }
                        }
                        runOnUiThread{result.success(answer)}
                    }catch(_:Exception){runOnUiThread{result.error("network","Controleer Tailscale en je verbinding.",null)}}
                }
            }else try{
                val answer:Any?=when(call.method){
                    "preferences" -> Store.defaults().put("next",Store.nextModels).toString()
                    "setPreferences" -> {Store.saveDefaults(text);true}
                    "nextModels" -> {Store.nextModels=JSONObject(text);true}
                    "chats" -> Store.loadChats()
                    "saveChats" -> {Store.saveChats(text);true}
                    "theme" -> getSharedPreferences("appearance", MODE_PRIVATE).getString("mode", "system")
                    "setTheme" -> {
                        require(text in setOf("light", "dark", "system"))
                        getSharedPreferences("appearance", MODE_PRIVATE).edit().putString("mode", text).apply()
                        null
                    }
                    "level" -> Omi.current?.level() ?: 0.0
                    "state" -> Omi.state()+mapOf("playing" to (player?.isPlaying?:false),"position" to (player?.currentPosition?:0),"playingId" to playingId)
                    "connect" -> {connect();null}
                    "disconnect"->{Omi.current?.disconnect();null}
                    "draftTitle"->{Omi.draftTitle=text;null}
                    "begin"->{checkNotNull(Omi.current).begin(text,call.argument<Boolean>("autoTitle")==true);null}
                    "mark"->Omi.current?.mark()
                    "entry"->{
                        val index=call.argument<Int>("index")?:-1
                        val kind=call.argument<String>("kind")?:"Notitie"
                        val active=Omi.current
                        if(active!=null)active.editEntry(id,index,ms.toLong(),kind,text)
                        else Store.editSaved(id,index,ms.toLong(),kind,text)
                        true
                    }
                    "copyTranscript","chatgpt"->transcript(text,call.method=="chatgpt")
                    "pause"->{Omi.current?.pause();null}
                    "stop"->Omi.current?.stopRecording()
                    "play"->{
                        if(playingId!=id){
                            releasePlayer()
                            player=MediaPlayer().apply{
                                setDataSource(Store.audio(id).absolutePath)
                                prepare()
                                setOnCompletionListener{ releasePlayer() }
                            }
                            playingId=id
                        }
                        handler.removeCallbacks(stopClip)
                        clipEnd=call.argument<Number>("end")?.toInt()?:-1
                        if(ms>=0){
                            if(Build.VERSION.SDK_INT>=26)player?.seekTo(ms.toLong(),MediaPlayer.SEEK_CLOSEST)
                            else player?.seekTo(ms)
                        }
                        player?.start()
                        if(clipEnd>=0)handler.postDelayed(stopClip,250)
                        null
                    }
                    "hold"->{player?.pause();null}
                    "release"->{releasePlayer();null}
                    "delete"->{releasePlayer();Store.delete(id);null}
                    "rename"->{Store.change(id,text,null,false);null}
                    "retry"->{Store.change(id,null,call.argument<String>("segments"),true,call.argument<String>("notesModel"),call.argument<String>("audioModel"));null}
                    "share"->{
                        val send=Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT,text)
                        if(text.length>=180000)shareFile(text,false)
                        else startActivity(Intent.createChooser(send,"Vergadering delen"))
                        null
                    }
                    else -> throw IllegalArgumentException()
                }
                result.success(answer)
            }catch(e:Exception){ result.error("app",if(call.method=="play")"Audio kan niet worden afgespeeld." else e.message?:"Probeer het opnieuw.",null) }
        }
    }
}
