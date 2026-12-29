package app.scoretrackrr.mobile

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class CameraToolsTest {
    @Test fun correctionsRequireEveryDieAndOnlyKeepRelevantFields() {
        val frame = CameraReading(JSONObject("""{"dice":[{"x":0.3,"y":0.4,"labelY":0.2,"value":6}],"distances":[]}"""))
        assertEquals(0.2f, frame.dice.single().y, 0.001f)
        assertEquals(listOf(6,0,0), frame.choices(3))
        assertNull(scannedRoll(frame.choices(3), 3, emptyMap()))
        assertNull(scannedRoll(listOf(4,2,7), 3, emptyMap()))
        assertNull(scannedRoll(listOf(4,2), 3, emptyMap()))
        val fields = mapOf("throws" to "2", "keep0" to "true", "d1" to "5")
        assertEquals(mapOf("throws" to "2", "d1" to "4", "d2" to "2", "d3" to "1"),
            scannedRoll(listOf(4,2,1), 3, fields))
        assertEquals("11", scannedRoll(List(5){6}, 5, mapOf("category" to "11"))?.get("category"))
    }
}
