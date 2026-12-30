package app.scoretrackrr.mobile

import org.junit.Assert.*
import org.junit.Test

class YamsTest {
    private val category = payload("id" to "category", "type" to "select", "value" to "1", "choices" to listOf(
        payload("id" to "1", "name" to "Twos"), payload("id" to "9", "name" to "Small straight"),
        payload("id" to "12", "name" to "Chance")
    ))
    private val points = numberField("points", 0..125).put("scoresByCategory", payload(
        "1" to listOf(0, 2, 4, 6, 8, 10), "9" to listOf(0, 125), "12" to (listOf(0) + (5..30))
    ))
    private val fields = listOf(category, points)
    private val draft = mutableMapOf<String, String>()
    private fun scores() = YamsScores(fields, draft)

    private fun checkScores(expected: Boolean, vararg values: String) {
        for (raw in values) {
            draft["points"] = raw
            assertEquals("Score '$raw'", expected, scores().valid)
        }
    }

    @Test fun scannedDiceDoNotChooseTheFirstOpenRow() {
        val faces = List(5) { 6 }
        val scan = requireNotNull(scannedRoll(faces, 5, emptyMap())).toMutableMap()
        assertNull(category.chosenYamsCell(scan))
        scan.chooseYamsCategory(category, "1")
        assertEquals("Twos", category.chosenYamsCell(scan)?.name)
        val again = requireNotNull(scannedRoll(faces, 5, scan))
        assertEquals("Twos", category.chosenYamsCell(again)?.name)
        assertNull(category.chosenYamsCell(scan + ("category" to "already-filled")))
    }

    @Test fun sixButtonsRequireAnExplicitScoreAndRejectImpossibleValuesBeforePreview() {
        assertEquals("Twos", scores().label)
        assertTrue(scores().buttons)
        assertEquals(listOf(0, 2, 4, 6, 8, 10), scores().choices)
        assertFalse(scores().valid)
        checkScores(true, "0")
        checkScores(false, "3")
        checkScores(true, "10")
    }

    @Test fun changingCategoryClearsEvenZeroAndPreservesDiceAndCustomStraightValues() {
        draft["points"] = "0"
        draft["d1"] = "4"
        draft.chooseYamsCategory(category, "1")
        assertTrue(scores().valid)
        draft.chooseYamsCategory(category, "9")
        assertFalse(scores().valid)
        assertEquals("4", draft["d1"])
        assertEquals(listOf(0, 125), scores().choices)
        assertTrue(scores().buttons)
        checkScores(true, "125")
    }

    @Test fun manualInputChecksTheExactListInsteadOfTheOverallScoreRange() {
        draft.chooseYamsCategory(category, "12")
        assertFalse(scores().buttons)
        checkScores(false, "", "1", "4", "31", "125", "+5")
        checkScores(true, "0", "5", "30")
        draft.chooseYamsCategory(category, "0")
        checkScores(false, "0")
    }
}
