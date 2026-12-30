package nl.jos.omi_notulen

import android.app.*
import android.app.job.*
import android.content.*
import android.os.*
import org.json.*
import java.io.*
import java.net.*
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import kotlin.concurrent.thread

object Store {
    private lateinit var ctx: Context
    private val preferences get()=ctx.getSharedPreferences("models",Context.MODE_PRIVATE)
    private val chats get()=File(ctx.filesDir,"chats.json")
    fun defaults() = JSONObject(preferences.getString("defaults","{}")!!)
    var nextModels:JSONObject?
        get()=preferences.getString("next",null)?.let{JSONObject(it)}
        set(value){preferences.edit().putString("next",value?.toString()).apply()}
    fun saveDefaults(json:String){
        preferences.edit().putString("defaults",json).apply()
    }
    fun loadChats()=if(chats.exists())chats.readText() else "[]"
    fun saveChats(json:String){
        val tmp=File(ctx.filesDir,"chats.tmp")
        tmp.writeText(json)
        check(tmp.renameTo(chats))
    }
    private val dir get()=File(ctx.filesDir,"sessions")
    private val scheduler get()=ctx.getSystemService(JobScheduler::class.java)
    fun file(id:String) = File(dir,UUID.fromString(id).toString()+".json")
    fun audio(id:String)=File(dir,UUID.fromString(id).toString()+".audio")
    @Synchronized fun init(context:Context){
        if(::ctx.isInitialized)return
        ctx=context.applicationContext
        dir.mkdirs()
        if(Build.VERSION.SDK_INT>=26) {
            for((id,title) in mapOf("omi" to "Omi-opname","results" to "Transcripties"))
                ctx.getSystemService(NotificationManager::class.java).createNotificationChannel(
                    NotificationChannel(id,title,if(id=="omi") 2 else 3))
        }
        for(m in all()){
            val id=m.getString("id")
            val audio=audio(id)
            when(m.getString("status")){
                "recording" -> {
                    if(audio.exists() && audio.length()>80){
                        val codec=m.getInt("codec")
                        if(codec<20) AudioFile.repair(audio,if(codec==1||codec==11)8000 else 16000)
                        save(m.put("status","queue").put("interrupted",true))
                        schedule(id)
                    }else file(id).delete()
                }
                "queue","working","notes","retry" -> if(scheduler.getPendingJob(id.hashCode())==null) schedule(id)
            }
        }
        cleanup()
    }
    fun notif(channel:String,title:String,text:String):Notification.Builder {
        val intent=Intent(ctx,MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val open=PendingIntent.getActivity(ctx,0,intent,PendingIntent.FLAG_IMMUTABLE)
        val builder=if(Build.VERSION.SDK_INT>=26) Notification.Builder(ctx,channel) else Notification.Builder(ctx)
        return builder.setSmallIcon(R.drawable.ic_wave).setContentTitle(title).setContentText(text).setContentIntent(open)
    }
    @Synchronized fun all():List<JSONObject> = dir.listFiles()?.filter{it.extension=="json"}
        ?.mapNotNull{runCatching{ JSONObject(it.readText()) }.getOrNull()}?.sortedByDescending{it.getLong("date")}?:emptyList()
    @Synchronized fun cleanup(){
        for(m in all()) {
            val at=m.optLong("completed")
            if(at>0 && !m.optBoolean("retranscribe") && System.currentTimeMillis()-at>604800000L) audio(m.getString("id")).delete()
        }
    }
    @Synchronized fun get(id:String)=file(id).takeIf{it.exists()}?.let{JSONObject(it.readText())}
    @Synchronized fun save(m:JSONObject){
        val f=file(m.getString("id"))
        val tmp=File(dir,f.name+".tmp")
        tmp.writeText(m.toString())
        check(tmp.renameTo(f))
    }
    @Synchronized fun editSaved(id:String,index:Int,ms:Long,kind:String,text:String){
        val m=checkNotNull(get(id)){"Vergadering niet gevonden"}
        editEntry(m,index,ms,kind,text)
    }
    @Synchronized fun editEntry(m:JSONObject,index:Int,ms:Long,kind:String,text:String){
        val entries=m.optJSONArray("entries")?:JSONArray().also{ array ->
            val marks=m.getJSONArray("marks")
            for(i in 0 until marks.length())array.put(JSONObject().put("mark",i).put("ms",marks.getLong(i))
                .put("kind","Belangrijk").put("text",""))
            m.put("entries",array)
        }
        if(index<0){
            require(text.isNotBlank())
            entries.put(JSONObject().put("ms",ms).put("text",text).put("kind","Notitie"))
        }else{
            val entry=entries.getJSONObject(index)
            if(entry.has("mark"))entry.put("kind",kind).put("text",text)
            else if(text.isBlank())entries.remove(index)
            else entry.put("text",text)
        }
        save(m)
    }
    fun schedule(id:String){
        val extras=PersistableBundle().apply{putString("id",id)}
        val job=JobInfo.Builder(id.hashCode(),ComponentName(ctx,Sync::class.java))
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY).setPersisted(true)
            .setExtras(extras).setBackoffCriteria(30000,JobInfo.BACKOFF_POLICY_LINEAR).build()
        scheduler.schedule(job)
    }
    @Synchronized fun delete(id:String){
        val job=get(id)?.optString("jobId",id)?:id
        scheduler.cancel(id.hashCode())
        file(id).delete()
        audio(id).delete()
        thread {runCatching{api("/"+job+"/job","DELETE")}}
    }
    @Synchronized fun change(id:String,title:String?,segments:String?,retry:Boolean,notesModel:String?=null,audioModel:String?=null){
        val m=get(id)?:return
        if(title!=null)m.put("title",title).put("autoTitle",false)
        if(segments!=null)m.put("segments",JSONArray(segments))
        if(retry && notesModel==null && audioModel==null && segments==null &&
           m.optString("status") in listOf("queue","retry")){
            schedule(id)
            return
        }
        if(retry){
            val redoAudio=audioModel!=null || m.optJSONArray("segments").let{it==null || it.length()==0}
            if(redoAudio)check(audio(id).exists()){"Audio is niet meer beschikbaar."}
            if(segments!=null)m.remove("notes")
            if(notesModel!=null)m.put("notesModel",notesModel)
            if(audioModel!=null)m.put("audioModel",audioModel)
            // A new server job prevents a previous result from winning a retry.
            m.put("jobId",UUID.randomUUID().toString())
            m.put("retranscribe",redoAudio)
            m.put("status","queue")
            m.put("generation",m.optInt("generation")+1)
        }
        save(m)
        if(retry)schedule(id)
    }
    fun api(path:String,method:String="GET",bytes:ByteArray?=null,offset:Long=-1):JSONObject {
        val c=URL("https://${ctx.getString(R.string.omi_host)}:8443"+path).openConnection() as HttpURLConnection
        try {
            c.connectTimeout=10000
            c.readTimeout=if(path=="/chat")155000 else 35000
            c.instanceFollowRedirects=false
            c.setRequestProperty("X-Omi-App","1")
            c.requestMethod=method
            if(offset>=0)c.setRequestProperty("X-Offset",offset.toString())
            if(bytes!=null){
                c.doOutput=true
                c.setFixedLengthStreamingMode(bytes.size)
                c.setRequestProperty("Content-Type","application/octet-stream")
                c.outputStream.use{it.write(bytes)}
            }
            if(c.responseCode!=200)throw IOException("Server: "+c.responseCode)
            return JSONObject(c.inputStream.bufferedReader().use{it.readText()})
        } finally { c.disconnect() }
    }
}

class Sync:JobService(){
    private val workers=ConcurrentHashMap<Int,Thread>()
    override fun onStartJob(p:JobParameters):Boolean{
        Store.init(this)
        val id=p.extras.getString("id")?:return false
        val t=thread(start=false){
            var again=true
            try { again=runJob(id) } catch(_:InterruptedException){return@thread}
            catch(_:Exception){
                synchronized(Store) {
                    if(!Thread.currentThread().isInterrupted)Store.get(id)?.let{
                        if(it.optString("status") in listOf("queue","working","notes"))Store.save(it.put("status","retry"))
                    }
                }
            } finally {
                if(workers.remove(p.jobId,Thread.currentThread())) jobFinished(p,again)
            }
        }
        workers[p.jobId]=t
        t.start()
        return true
    }
    override fun onStopJob(p:JobParameters):Boolean{
        workers.remove(p.jobId)?.interrupt()
        return true
    }
    private fun runJob(id:String):Boolean{
        val m=Store.get(id)?:return false
        val path="/"+m.optString("jobId",id)+"/"
        val gen=m.optInt("generation")
        fun valid() = !Thread.currentThread().isInterrupted && Store.get(id)?.optInt("generation")==gen
        val payload=JSONObject().put("marks",m.getJSONArray("marks"))
            .put("audioModel",m.optString("audioModel","local"))
            .put("notesModel",m.optString("notesModel","deepseek:deepseek-flash"))
        var state=Store.api(path+"job")
        if(state.getString("status")=="upload" && !m.optBoolean("retranscribe") && (m.optJSONArray("segments")?.length()?:0)>0){
            if(!valid())return false
            state=Store.api(path+"notes","POST",payload.put("segments",m.getJSONArray("segments")).toString().toByteArray())
        }else if(state.getString("status")=="upload"){
            val f=Store.audio(id)
            if(!f.exists())return false
            RandomAccessFile(f,"r").use{r->
                var off=state.getLong("offset")
                r.seek(off)
                while(off<r.length()){
                    if(!valid())return false
                    val buf=ByteArray(minOf(1048576L,r.length()-off).toInt())
                    r.readFully(buf)
                    off=Store.api(path+"part","POST",buf,off).getLong("offset")
                }
                if(!valid())return false
                state=Store.api(path+"start","POST",payload.toString().toByteArray(),off)
            }
        }
        for(i in 0..55){
            val status=state.getString("status")
            val done=status!="working" && status!="notes"
            synchronized(Store){
                if(!valid())return false
                val local=Store.get(id)?:return false
                local.put("status",status)
                if((state.optJSONArray("segments")?.length()?:0)>0){
                    if(local.optBoolean("retranscribe") || status=="transcript")local.remove("notes")
                    if(local.optBoolean("retranscribe") || (local.optJSONArray("segments")?.length()?:0)==0)
                        local.put("transcribedWith",state.optString("audioModel","local"))
                    local.put("segments",state.getJSONArray("segments"))
                    local.put("retranscribe",false)
                    if(local.optLong("completed")==0L && status!="silent") local.put("completed",System.currentTimeMillis())
                }
                if(done)local.put("retranscribe",false)
                if(state.has("notes")){
                    val notes=state.getJSONObject("notes")
                    local.put("notes",notes).put("summarizedWith",state.optString("notesModel","deepseek:deepseek-flash"))
                    val title=notes.optString("title").trim()
                    if(local.optBoolean("autoTitle") && title.isNotEmpty())local.put("title",title)
                }
                Store.save(local)
                if(done){
                    val label=when(status){
                        "done"->"Notulen klaar"
                        "key"->"Transcript klaar · kies een model voor notulen"
                        "transcript"->"Transcript klaar"
                        "audioKey","audioError"->"Controleer het audiomodel"
                        "silent"->"Geen spraak gevonden"
                        "error"->"Transcriptie mislukt"
                        else->"Transcript klaar · controleer de notulen"
                    }
                    getSystemService(NotificationManager::class.java).notify(id.hashCode(),
                        Store.notif("results",label,local.getString("title")).setAutoCancel(true).build())
                }
            }
            if(done){
                if(valid())runCatching{ Store.api(path+"job","DELETE") }
                return false
            }
            Thread.sleep(if(i<5)3000 else 8000)
            state=Store.api(path+"job")
        }
        return true
    }
}
