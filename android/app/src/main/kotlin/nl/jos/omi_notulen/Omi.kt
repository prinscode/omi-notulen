@file:Suppress("DEPRECATION")
package nl.jos.omi_notulen

import android.annotation.SuppressLint
import android.app.*
import android.bluetooth.*
import android.bluetooth.le.*
import android.content.*
import android.os.*
import org.json.*
import java.util.UUID

@SuppressLint("MissingPermission")
class Omi:Service(){
    companion object{
        var current: Omi?=null
        var draftTitle=""
        var beforeRecording: (() -> Unit)?=null
        var info="Niet verbonden"
        var deviceName="Omi"
        private val svc=UUID.fromString("19b10000-e8f2-537e-4f6c-d104768a1214")
        private val data=UUID.fromString("19b10001-e8f2-537e-4f6c-d104768a1214")
        private val format=UUID.fromString("19b10002-e8f2-537e-4f6c-d104768a1214")
        private val cccd=UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
        private val buttonSvc=UUID.fromString("23ba7924-0000-1000-7450-346eac492e92")
        private val button=UUID.fromString("23ba7925-0000-1000-7450-346eac492e92")
        private val batterySvc=UUID.fromString("0000180f-0000-1000-8000-00805f9b34fb")
        private val batteryLevel=UUID.fromString("00002a19-0000-1000-8000-00805f9b34fb")
        fun state():Map<String,Any> {
            val s=current
            return mapOf("info" to info,"device" to deviceName,"active" to (s!=null),"ready" to (s?.ready==true),
                "live" to (s?.live()==true),"battery" to (s?.battery?:-1),"codec" to (s?.codec?:-1),
                "recording" to (s?.audio!=null),"paused" to (s?.paused==true),
                "button" to (s?.buttonEnabled==true), "meetingId" to (s?.meeting?.optString("id")?:""),
                "stoppedByButton" to (s?.stoppedByButton?:""),
                "entries" to (s?.meeting?.optJSONArray("entries")?.toString()?:"[]"),
                "ms" to (s?.audio?.ms?:0L),"marks" to (s?.meeting?.optJSONArray("marks")?.length()?:0))
        }
    }
    private val h=Handler(Looper.getMainLooper())
    private var ready=false
    private var buttonEnabled=false
    private var buttonPending=false
    private var buttonAttempts=0
    private val wearableButton=WearableButton()
    private var battery=-1
    private var codec=-1
    private var audio:AudioFile?=null
    private var meeting:JSONObject?=null
    private var paused=false
    private var stoppedByButton:String?=null
    private var lastPacket=0L
    private var lastGap=-1L
    private var meter: AudioMeter? = null
    private var lastRead = 0L
    fun level(): Double {
        if (!live() || paused || ending) return 0.0
        lastRead = now()
        val active = meter ?: AudioMeter(codec).also { meter = it }
        return active.takeLevel()
    }
    private fun stopMeter() {
        meter?.close()
        meter = null
    }
    private var gatt:BluetoothGatt?=null
    private var device:BluetoothDevice?=null
    private var scanner:BluetoothLeScanner?=null
    private var ending=false
    private var clock=0
    private var idleSince=0L
    private fun now()=SystemClock.elapsedRealtime()
    private fun live()=ready && lastPacket>0 && now()-lastPacket<2500
    private val wake by lazy { getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK,"omi:meeting") }
    private val packets=Packets({ gap() },{bytes->
        if(!paused) {
            audio?.add(bytes)
            meter?.offer(bytes)
        }
    })
    private fun gap(){
        val at=audio?.ms?:return
        if(!paused && at!=lastGap){
            meeting?.getJSONArray("gaps")?.put(at)
            lastGap=at
        }
    }
    private fun notifyText() = when {
        audio!=null && paused -> "Gepauzeerd"
        audio!=null && !live() -> "Geen audio · controleer de Omi"
        audio!=null && buttonEnabled -> "Opname loopt · dubbelklik om te stoppen"
        audio!=null -> "Opname loopt"
        stoppedByButton!=null && live() -> "Opname gestopt · druk kort voor een nieuwe"
        buttonEnabled && live() -> "Druk kort op je Omi om op te nemen"
        else -> info
    }
    private fun note():Notification{
        val builder=Store.notif("omi","Omi Notulen",notifyText()).setOngoing(true).setOnlyAlertOnce(true)
        val action=if(audio==null)"end" else "stop"
        val stop=PendingIntent.getService(this,1,Intent(this,Omi::class.java).setAction(action),PendingIntent.FLAG_IMMUTABLE)
        if(audio!=null && !paused){
            val marker=PendingIntent.getService(this,2,Intent(this,Omi::class.java).setAction("mark"),
                PendingIntent.FLAG_IMMUTABLE)
            builder.addAction(0,"Markeer (${meeting?.getJSONArray("marks")?.length()})",marker)
        }
        builder.addAction(0,if(audio==null)"Loskoppelen" else "Stop opname",stop)
        return builder.build()
    }
    private fun display(text:String){
        info=text
        if(!ending)getSystemService(NotificationManager::class.java).notify(43,note())
    }
    override fun onBind(intent:Intent?)=null
    override fun onCreate(){
        super.onCreate()
        Store.init(this)
        current=this
        idleSince=now()
        info="Omi zoeken…"
        startForeground(43,note())
        h.postDelayed(tick,1000)
    }
    override fun onStartCommand(intent:Intent?,flags:Int,startId:Int):Int{
        if(intent?.action=="end"){
            if(audio==null)end("Niet verbonden")
        }else if(intent?.action=="stop"){
            stopRecording()
            if(device==null)end("Niet verbonden")
        }else if(intent?.action=="mark"){
            if(audio!=null && !paused)runCatching { mark() }
            else if(device==null)end("Niet verbonden")
        }else if(gatt==null && scanner==null)scan()
        return START_NOT_STICKY
    }
    private val tick=object:Runnable{
        override fun run(){
            if(ending)return
            if(meter!=null && now()-lastRead>1000)stopMeter()
            // A live wearable with a button can start a meeting even with the screen off.
            if(audio==null && buttonEnabled && live())idleSince=now()
            if(audio==null && now()-idleSince>300000){end("Verbinding verlopen");return}
            if(ready && !live() && info!="Geen audio · controleer je Omi"){
                gap()
                display("Geen audio · controleer je Omi")
            }
            if(ready && live() && info!="Verbonden")display("Verbonden")
            if(audio!=null && ++clock%5==0) runCatching{
                audio?.flush()
                Store.save(meeting!!.put("ms",audio!!.ms))
                if(!wake.isHeld)wake.acquire(3600000L)
            }.onFailure{stopRecording();end("Opslagfout · controleer vrije ruimte")}
            h.postDelayed(this,1000)
        }
    }
    private fun scan(){
        try{
            val adapter=getSystemService(BluetoothManager::class.java).adapter
            if(adapter?.isEnabled!=true){end("Schakel Bluetooth in");return}
            scanner=adapter.bluetoothLeScanner
            scanner?.startScan(null,ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build(),scanCb)
            h.postDelayed({if(scanner!=null)end("Geen Omi gevonden · probeer opnieuw")},18000)
        }catch(_:Exception){end("Controleer Bluetooth en machtigingen")}
    }
    private val scanCb=object:ScanCallback(){
        override fun onScanFailed(errorCode:Int){ if(scanner!=null)end("Zoeken mislukt · probeer opnieuw") }
        override fun onScanResult(callbackType:Int,result:ScanResult){
            if(scanner==null || ending)return
            val name=result.scanRecord?.deviceName?:result.device.name?:""
            if(!name.startsWith("Omi",true) && result.scanRecord?.serviceUuids?.contains(ParcelUuid(svc))!=true)return
            deviceName=name.ifBlank{"Omi"}
            device=result.device
            stopScan()
            connect()
        }
    }
    private fun stopScan(){
        runCatching{scanner?.stopScan(scanCb)}
        scanner=null
    }
    private var setup:LinkSetup?=null
    private var retry=false
    private fun connect(){
        if(ending || gatt!=null)return
        display(if(audio==null && !retry)"Verbinden…" else "Opnieuw verbinden…")
        try{
            val g=device!!.connectGatt(this,false,cb,BluetoothDevice.TRANSPORT_LE)
                ?:return lost("Android start Bluetooth niet")
            gatt=g
            setup=LinkSetup(GattPort(g), !retry).also{it.start()}
        }catch(e:Exception){lost("Verbinden · ${e.javaClass.simpleName}")}
    }
    private inner class GattPort(val g: BluetoothGatt): LinkSetup.Port {
        override fun after(ms: Long, action: Runnable) {
            h.postDelayed({dispatch(g){action.run()}}, ms)
        }
        override fun status(text: String) = display(if(retry)"Nog een poging · $text" else text)
        override fun discover() = g.discoverServices()
        override fun requestMtu() = g.requestMtu(247)
        override fun readCodec(): Boolean {
            val c=g.getService(svc)?.getCharacteristic(format) ?: return false
            return g.readCharacteristic(c)
        }
        override fun enableAudio(): Boolean {
            val stream=g.getService(svc)?.getCharacteristic(data) ?: return false
            val desc=stream.getDescriptor(cccd)
            if(desc==null){
                setup?.fail("meldingsdescriptor ontbreekt")
                return false
            }
            if(!g.setCharacteristicNotification(stream,true))return false
            val value=BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
            return if(Build.VERSION.SDK_INT>=33){
                val code=g.writeDescriptor(desc,value)
                if(code!=BluetoothStatusCodes.SUCCESS && code!=BluetoothStatusCodes.ERROR_GATT_WRITE_REQUEST_BUSY)
                    setup?.fail("Android $code")
                code==BluetoothStatusCodes.SUCCESS
            }else{
                desc.value=value
                g.writeDescriptor(desc)
            }
        }
        override fun ready(codec:Int){
            if(audio!=null && this@Omi.codec!=codec){
                stopRecording()
                end("Audioformaat gewijzigd · start een nieuwe opname")
                return
            }
            this@Omi.codec=codec
            this@Omi.ready=true
            display("Wachten op audio…")
            // Battery data is optional and must never tear down a working audio link.
            val reading=runCatching { g.getService(batterySvc)?.getCharacteristic(batteryLevel)?.let{g.readCharacteristic(it)} }.getOrNull()
            if(reading!=true)listenForButton(g)
            else h.postDelayed({ dispatch(g){listenForButton(g)} },1500)
        }
        override fun failed(reason:String)=lost(reason)
    }
    // A missing battery callback or a busy GATT queue must not disable the button.
    private fun listenForButton(g:BluetoothGatt){
        if(!ready || buttonEnabled || buttonPending || buttonAttempts>=3)return
        buttonAttempts++
        buttonPending=runCatching {
            val c=g.getService(buttonSvc)?.getCharacteristic(button) ?: return
            val d=c.getDescriptor(cccd) ?: return
            if(!g.setCharacteristicNotification(c,true))return@runCatching false
            val enable=BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
            if(Build.VERSION.SDK_INT>=33)g.writeDescriptor(d,enable)==BluetoothStatusCodes.SUCCESS
            else { d.value=enable;g.writeDescriptor(d) }
        }.getOrDefault(false)
        if(!buttonPending)retryButton(g)
    }
    private fun retryButton(g:BluetoothGatt){
        if(buttonAttempts<3)h.postDelayed({dispatch(g){listenForButton(g)}},500)
    }
    private fun lost(reason:String){
        if(ending)return
        gap()
        ready=false
        lastPacket=0L
        packets.reset()
        closeGatt()
        if(audio==null && retry)end("Verbinding mislukt · $reason")
        else {
            retry=true
            display("Opnieuw verbinden… $reason")
            h.postDelayed({connect()},2500)
        }
    }
    private fun closeGatt(){
        stopMeter()
        buttonEnabled=false
        buttonPending=false
        buttonAttempts=0
        setup?.close()
        setup=null
        val g=gatt
        gatt=null
        runCatching{g?.disconnect()}
        runCatching{g?.close()}
    }
    private fun end(message:String){
        ending=true
        info=message
        stopScan()
        closeGatt()
        stopSelf()
    }
    override fun onDestroy(){
        ending=true
        h.removeCallbacksAndMessages(null)
        stopScan()
        closeGatt()
        if(audio!=null)stopRecording()
        if(current===this)current=null
        super.onDestroy()
    }
    private fun dispatch(g:BluetoothGatt,block:()->Unit){
        h.post{
            if(gatt===g && !ending)try{block()}catch(e:Exception){setup?.fail(e.javaClass.simpleName)}
        }
    }
    private val cb=object:BluetoothGattCallback(){
        override fun onConnectionStateChange(g:BluetoothGatt,status:Int,newState:Int)=dispatch(g){
            if(status!=0)setup?.fail("GATT $status")
            else if(newState==BluetoothProfile.STATE_DISCONNECTED)setup?.fail("verbinding verbroken")
            else if(newState==BluetoothProfile.STATE_CONNECTED)setup?.connected()
        }
        override fun onMtuChanged(g:BluetoothGatt,mtu:Int,status:Int)=dispatch(g){
            setup?.mtuChanged(mtu,status)
        }
        override fun onServicesDiscovered(g:BluetoothGatt,status:Int)=dispatch(g){
            val service=g.getService(svc)
            setup?.services(status,service?.getCharacteristic(data)!=null,service?.getCharacteristic(format)!=null)
        }
        override fun onCharacteristicRead(g:BluetoothGatt,c:BluetoothGattCharacteristic,status:Int){
            read(g,c.uuid,c.value,status)
        }
        override fun onCharacteristicRead(g:BluetoothGatt,c:BluetoothGattCharacteristic,value:ByteArray,status:Int){
            read(g,c.uuid,value,status)
        }
        private fun read(g:BluetoothGatt,id:UUID,bytes:ByteArray?,status:Int){
            val value=bytes?.firstOrNull()?.toInt()?.and(255)?:-1
            dispatch(g){
                if(id==batteryLevel){
                    if(status==0 && value in 0..100)battery=value
                    listenForButton(g)
                }
                if(id==format)setup?.codecRead(value,status)
            }
        }
        override fun onDescriptorWrite(g:BluetoothGatt,d:BluetoothGattDescriptor,status:Int)=dispatch(g){
            if(d.uuid==cccd && d.characteristic.uuid==button){
                buttonPending=false
                buttonEnabled=status==0
                if(!buttonEnabled)retryButton(g)
                display(info)
            }
            if(d.uuid==cccd && d.characteristic.uuid==data)setup?.subscribed(status)
        }
        override fun onCharacteristicChanged(g:BluetoothGatt,c:BluetoothGattCharacteristic){
            changed(g,c.uuid,c.value?.copyOf()?:return)
        }
        override fun onCharacteristicChanged(g:BluetoothGatt,c:BluetoothGattCharacteristic,value:ByteArray){
            changed(g,c.uuid,value)
        }
        private fun changed(g:BluetoothGatt,id:UUID,value:ByteArray){
            if(id==data)received(g,value)
            if(id==button){
                val event=value.firstOrNull()?.toInt() ?: return
                dispatch(g){ handleTap(event) }
            }
        }
    }
    private fun handleTap(event:Int){
        when(wearableButton.tap(event,now(),buttonEnabled,live(),audio!=null,paused)){
            WearableButton.Action.START -> {
                val title=draftTitle.trim()
                val fallback=java.text.SimpleDateFormat("'Overleg · 'd MMM HH:mm",java.util.Locale.forLanguageTag("nl-NL"))
                try{
                    begin(title.ifBlank{fallback.format(java.util.Date())},title.isEmpty())
                }catch(_:Exception){
                    if(audio==null)end("Opname starten mislukt · controleer vrije ruimte")
                }
            }
            WearableButton.Action.MARK -> runCatching { mark() }
            WearableButton.Action.STOP -> {
                stoppedByButton=stopRecording()
                display(info)
            }
            WearableButton.Action.IGNORE -> Unit
        }
    }
    private fun received(g:BluetoothGatt,bytes:ByteArray)=dispatch(g){
        if(lastPacket>0 && now()-lastPacket>2500)gap()
        lastPacket=now()
        try {packets.push(bytes)}catch(_:java.io.IOException){stopRecording();end("Opslagfout")}
    }
    fun begin(title:String,autoTitle:Boolean){
        check(audio==null && live()){"Wacht op audio van je Omi."}
        beforeRecording?.invoke()
        val id=UUID.randomUUID().toString()
        val models=Store.nextModels?:Store.defaults()
        val m=JSONObject().put("id",id).put("date",System.currentTimeMillis()).put("title",title)
            .put("audioModel",models.optString("audioModel","local"))
            .put("notesModel",models.optString("notesModel","deepseek:deepseek-flash"))
            .put("entries",JSONArray()).put("autoTitle",autoTitle)
            .put("status","recording").put("codec",codec).put("marks",JSONArray()).put("gaps",JSONArray()).put("ms",0)
        packets.reset()
        lastGap=-1
        paused=false
        Store.save(m)
        audio=try{AudioFile(Store.audio(id),codec)}catch(e:Exception){
            Store.file(id).delete()
            throw e
        }
        meeting=m
        stoppedByButton=null
        draftTitle=""
        Store.nextModels=null
        wake.acquire(3600000L)
        display("Verbonden")
    }
    fun pause(){
        check(audio!=null)
        packets.finish()
        paused=!paused
        if(paused)stopMeter()
        display(info)
    }
    fun mark():Long{
        val m=checkNotNull(meeting)
        check(!paused)
        val ms=checkNotNull(audio).ms
        val marks=m.getJSONArray("marks")
        m.getJSONArray("entries").put(JSONObject().put("mark",marks.length()).put("ms",ms)
            .put("kind","Belangrijk").put("text",""))
        marks.put(ms)
        Store.save(m.put("ms",ms))
        display(info)
        return ms
    }
    fun editEntry(id:String,index:Int,ms:Long,kind:String,text:String){
        val m=meeting
        if(m!=null && m.getString("id")==id){
            Store.editEntry(m,index,ms.coerceIn(0L,audio!!.ms),kind,text)
        }else Store.editSaved(id,index,ms,kind,text)
    }
    fun stopRecording():String?{
        val a=audio?:return null
        val m=meeting!!
        val id=m.getString("id")
        runCatching{packets.finish()}
        val ok=runCatching{a.close()}.isSuccess
        audio=null
        paused=false
        meeting=null
        idleSince=now()
        if(wake.isHeld)wake.release()
        display(info)
        if(a.ms<50){
            Store.file(id).delete()
            a.file.delete()
            return null
        }
        Store.save(m.put("ms",a.ms).put("status",if(ok)"queue" else "error"))
        if(ok)Store.schedule(id)
        return id
    }
    fun disconnect(){if(audio==null)end("Niet verbonden")}
}
