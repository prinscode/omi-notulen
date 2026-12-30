package nl.jos.omi_notulen

import java.io.*
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID

// The BLE sequence number counts notifications, including fragments.
class Packets(val gap: () -> Unit, val packet: (ByteArray) -> Unit) {
    private var seq = -1
    private var index = -1
    private val buf = ByteArrayOutputStream()
    fun push(raw: ByteArray) {
        if (raw.size < 4) return
        val next = (raw[0].toInt() and 255) or ((raw[1].toInt() and 255) shl 8)
        val part = raw[2].toInt() and 255
        if(seq == next) return
        if(seq >= 0 && next != ((seq+1) and 65535)) {
            index = -1
            buf.reset()
            gap()
        }
        seq = next
        if (part==0) finish()
        if (part!=index+1 || buf.size()+raw.size>8200) {
            index = -1
            buf.reset()
            return
        }
        buf.write(raw,3,raw.size-3)
        index = part
    }
    fun finish() {
        if(buf.size()>0) packet(buf.toByteArray())
        buf.reset()
        index = -1
    }
    fun reset(){ buf.reset(); index = -1; seq = -1 }
}

private fun little(n:Int) = ByteBuffer.allocate(n).order(ByteOrder.LITTLE_ENDIAN)
internal fun opusHead() = little(19).put("OpusHead".toByteArray()).put(1).put(1).putShort(0)
    .putInt(16000).putShort(0).put(0).array()

internal fun muLawSample(b: Byte): Int {
    val u=b.toInt().inv() and 255
    val x=(((u and 15)*8+132) shl ((u shr 4) and 7))-132
    return if(u>=128) -x else x
}

class AudioFile(val file: File, val codec:Int): Closeable {
    private val opus = codec==20 || codec==21
    private val rate = if(codec==1 || codec==11) 8000 else 16000
    private val stream = FileOutputStream(file).buffered(32768)
    private var page=0
    private val serial=UUID.randomUUID().hashCode()
    private var samples=0L
    private var last:ByteArray?=null
    private val crcTable=IntArray(256){i->
        var c=i shl 24
        repeat(8){ c=(c shl 1) xor (if (c<0) 0x04c11db7 else 0) }
        c
    }
    val ms get()=samples*1000/(if(opus)48000 else rate)
    init {
        if(opus){
            writePage(opusHead(),2)
            writePage(little(19).put("OpusTags".toByteArray()).putInt(3).put("Omi".toByteArray()).putInt(0).array(),0)
        } else stream.write(ByteArray(44))
    }
    private fun writePage(bytes:ByteArray,flag:Int){
        val count=bytes.size/255+1
        val b=little(27+count+bytes.size).put("OggS".toByteArray()).put(0).put(flag.toByte())
            .putLong(samples).putInt(serial).putInt(page++).putInt(0).put(count.toByte())
        repeat(count-1){ b.put(255.toByte()) }
        b.put((bytes.size%255).toByte()).put(bytes)
        var crc=0
        for(v in b.array()) crc=(crc shl 8) xor crcTable[(crc ushr 24) xor (v.toInt() and 255)]
        b.putInt(22,crc)
        stream.write(b.array())
    }
    private fun ticks(bytes: ByteArray):Int {
        val toc=bytes[0].toInt() and 255
        val frame=when {
            toc>=128 -> 120 shl ((toc shr 3) and 3)
            toc>=96 -> 480 shl ((toc shr 3) and 1)
            else -> intArrayOf(480,960,1920,2880)[(toc shr 3) and 3]
        }
        return frame * when (toc and 3) {
            0 -> 1
            3 -> (bytes.getOrNull(1)?.toInt()?:0) and 63
            else -> 2
        }
    }
    fun add(bytes:ByteArray) {
        if(bytes.isEmpty())return
        if(opus) {
            val n=ticks(bytes)
            if(n !in 120..5760)return
            last?.let{ writePage(it,0) }
            samples+=n
            last=bytes
        } else if(codec==10 || codec==11) {
            val out=little(bytes.size*2)
            for(b in bytes)out.putShort(muLawSample(b).toShort())
            stream.write(out.array())
            samples+=bytes.size
        } else {
            stream.write(bytes,0,bytes.size and -2)
            samples+=bytes.size/2
        }
    }
    fun flush(){stream.flush()}
    override fun close(){
        last?.let { writePage(it,4) }
        stream.close()
        if(!opus) repair(file,rate)
    }
    companion object {
        fun repair(file:File,rate:Int){
            val size=(file.length()-44).toInt().coerceAtLeast(0)
            RandomAccessFile(file,"rw").use{
                it.write(little(44).put("RIFF".toByteArray()).putInt(size+36)
                    .put("WAVEfmt ".toByteArray()).putInt(16).putShort(1).putShort(1)
                    .putInt(rate).putInt(rate*2).putShort(2).putShort(16)
                    .put("data".toByteArray()).putInt(size).array())
            }
        }
    }
}
