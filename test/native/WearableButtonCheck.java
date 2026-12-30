import nl.jos.omi_notulen.WearableButton;
import static nl.jos.omi_notulen.WearableButton.Action.*;

class WearableButtonCheck {
    public static void main(String[] args) {
        var button = new WearableButton();
        check(button.tap(1, 0, false, true, false, false) == IGNORE);
        check(button.tap(1, 500, true, false, false, false) == IGNORE);
        check(button.tap(2, 1000, true, true, false, false) == IGNORE);
        check(button.tap(3, 1100, true, true, false, false) == IGNORE);
        check(button.tap(5, 1200, true, true, false, false) == IGNORE);
        check(button.tap(1, 1600, true, true, false, false) == IGNORE);
        check(button.tap(1, 2000, true, true, false, false) == START);
        check(button.tap(1, 2010, true, true, true, false) == IGNORE);
        check(button.tap(5, 2050, true, true, true, false) == IGNORE);
        check(button.tap(1, 2800, true, true, true, false) == MARK);
        check(button.tap(1, 3500, true, true, true, true) == IGNORE);
        check(button.tap(1, 400000, true, true, false, false) == START);
        check(button.tap(2, 400500, false, true, true, false) == IGNORE);
        check(button.tap(2, 400600, true, true, true, false) == STOP);
        check(button.tap(2, 400610, true, true, false, false) == IGNORE);
        check(button.tap(5, 400630, true, true, false, false) == IGNORE);
        check(button.tap(1, 400700, true, true, false, false) == IGNORE);
        check(button.tap(1, 401200, true, true, false, false) == IGNORE);
        check(button.tap(1, 401610, true, true, false, false) == START);
        check(button.tap(1, 402000, true, true, true, false) == MARK);
        check(button.tap(2, 402300, true, true, true, false) == STOP);
        check(button.tap(1, 403200, true, true, false, false) == IGNORE);
        check(button.tap(2, 410000, true, true, true, true) == STOP);
        check(button.tap(2, 420000, true, false, true, false) == STOP);
        System.out.println("Wearable tap: start, bookmark, stop, pause, gap, duplicate, third press, restart OK");
    }
    static void check(boolean value) {
        if (!value) throw new AssertionError();
    }
}
