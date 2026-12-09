/// Toleranzen und Kleinstdifferenzen (px) – jeder Wert beantwortet eine eigene Frage. Dieselbe Zahl
/// für verschiedene Fragen ist Zufall, nicht Design; im Zweifel lieber zwei Namen als einen, der
/// zwei Entscheidungen trägt. Fragen der Zeit („hat die App schon reagiert?") und der Policy
/// („wie weit darf etwas abweichen, bevor neu gesetzt oder eine Mindestbreite gelernt wird?")
/// stehen benannt in `Session`.
public enum Tol {
    /// Skalarer Vergleich mit zwei Pixeln Spielraum: Kachel-Erkennung (isTiled), „Lage und Höhe
    /// übernommen“ vor dem Mindestbreiten-Lernen, Größenänderung oder Verschiebung beim Ziehen.
    /// Rechtecke gegen ihr Soll vergibt `Planner.near` – der kennt die Rundung (ein Pixel) und
    /// braucht diesen Wert nicht
    public static let atTarget = 2.0
    /// Kleinste Differenz, die als Änderung zählt: eine Kante, die sich mindestens so weit bewegt
    /// hat, eine Breite, die mindestens so viel abweicht
    public static let minChange = 1.0
    /// Eine Kante hat sich mindestens so weit bewegt → der Nutzer hat die Spalten- bzw. Zeilengrenze
    /// gezogen (nicht das Fenster verschoben – das wäre: beide senkrechten Kanten anders)
    public static let edgeDragged = 16.0
    /// Zwei Fenster liegen an (fast) derselben Stelle: das eine ist der Tab des anderen, oder es ist
    /// das bereits gesehene vordere Fenster
    public static let samePlace = 16.0
    /// Ein Fenster liegt eindeutig in dieser Richtung (Fokus-Tasten), nicht bloß angrenzend
    public static let inDirection = 16.0
    /// Fenster liegt an einer erwarteten Stelle – in einer Spalte (x und Breite passen), bündig am
    /// Bildschirmrand, in einem freien Band, in derselben Zeile wie ein Nachbar. Locker, weil hier
    /// aus der Geometrie erschlossen wird, nicht nachgeführt: Erschließen und Übernahme
    public static let inColumn = 30.0
    /// Fenster füllt den ganzen Bildschirm (↩ findet das maximierte Fenster): Lage und Breite am
    /// Rand, Höhe (nahezu) voll
    public static let coversScreen = 30.0
}