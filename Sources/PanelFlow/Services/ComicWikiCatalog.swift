import Foundation
import SwiftUI
import AppKit
import ImageIO

enum WikiComicCategory: String, CaseIterable, Identifiable, Codable {
    case standalone = "Standalone"
    case event = "Event"
    case series = "Series"

    var id: String { rawValue }

    var badgeLabel: String {
        switch self {
        case .standalone: return "STANDALONE"
        case .event: return "EVENT"
        case .series: return "SERIES"
        }
    }

    var accentColor: Color {
        switch self {
        case .standalone: return Color(red: 0.32, green: 0.72, blue: 0.98)
        case .event: return Color(red: 1.0, green: 0.54, blue: 0.17)
        case .series: return Color(red: 0.64, green: 0.48, blue: 0.98)
        }
    }
}

struct WikiComicEntry: Identifiable, Hashable {
    let id: String
    let title: String
    let category: WikiComicCategory
    let publisher: String
    let era: String
    let years: String
    let issueCount: String
    let creators: String
    let tagline: String
    let synopsis: String
    let whyRead: String
    let keyCharacters: [String]
    let readingOrder: [String]
    let relatedIDs: [String]
    let wikipediaTitle: String
    let coverPalette: (top: UInt32, bottom: UInt32)

    static func == (lhs: WikiComicEntry, rhs: WikiComicEntry) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    var wikipediaURL: URL? {
        let encoded = wikipediaTitle.replacingOccurrences(of: " ", with: "_")
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? wikipediaTitle
        return URL(string: "https://en.wikipedia.org/wiki/\(encoded)")
    }
}

/// Curated encyclopedia of 50 essential standalone comic books, crossover event books, and running series,
/// with optional asynchronous Wikipedia cover-art enrichment and zero required API keys.
final class ComicWikiCatalog {

    private static let coverCache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 80
        return c
    }()

    static func entry(id: String) -> WikiComicEntry? {
        allEntries.first { $0.id == id }
    }

    static var publishers: [String] {
        Array(Set(allEntries.map(\.publisher))).sorted()
    }

    /// Optional lightweight fetch of the Wikipedia summary thumbnail for a wiki comic entry.
    /// Fails silently when offline so bespoke editorial covers always render cleanly.
    static func fetchCoverImage(for entry: WikiComicEntry) async -> NSImage? {
        let key = entry.id as NSString
        if let cached = coverCache.object(forKey: key) {
            return cached
        }
        let encoded = entry.wikipediaTitle
            .replacingOccurrences(of: " ", with: "_")
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? entry.wikipediaTitle
        guard let summaryURL = URL(string: "https://en.wikipedia.org/api/rest_v1/page/summary/\(encoded)") else {
            return nil
        }

        var req = URLRequest(url: summaryURL)
        req.timeoutInterval = 6.0
        req.setValue("PanelFlow/1.0 (macOS Comic Reader)", forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let thumb = json["thumbnail"] as? [String: Any],
              let src = thumb["source"] as? String,
              let imgURL = URL(string: src) else {
            return nil
        }

        var imgReq = URLRequest(url: imgURL)
        imgReq.timeoutInterval = 6.0
        imgReq.setValue("PanelFlow/1.0 (macOS Comic Reader)", forHTTPHeaderField: "User-Agent")

        guard let (imgData, imgResp) = try? await URLSession.shared.data(for: imgReq),
              let imgHTTP = imgResp as? HTTPURLResponse, imgHTTP.statusCode == 200,
              let cgSrc = CGImageSourceCreateWithData(imgData as CFData, nil),
              let cgImg = CGImageSourceCreateImageAtIndex(cgSrc, 0, nil) else {
            return nil
        }
        // Reject wide banners/logos or ultra-skinny strips so Wiki 2:3 poster cards NEVER distort or stretch!
        let aspect = Double(cgImg.width) / Double(max(1, cgImg.height))
        guard aspect >= 0.48 && aspect <= 0.96 else {
            return nil
        }
        let nsImage = NSImage(cgImage: cgImg, size: NSSize(width: cgImg.width, height: cgImg.height))
        coverCache.setObject(nsImage, forKey: key)
        return nsImage
    }

    // MARK: - 50 Curated Essential Comics (18 Standalone · 16 Event Books · 16 Running Series)

    static let allEntries: [WikiComicEntry] = [
        // ============================================================
        // STANDALONE BOOKS & GRAPHIC NOVELS (18)
        // ============================================================
        WikiComicEntry(
            id: "watchmen",
            title: "Watchmen",
            category: .standalone,
            publisher: "DC Comics",
            era: "Standalone Classic (Alternate 1985)",
            years: "1986–1987",
            issueCount: "12 issues",
            creators: "Alan Moore · Dave Gibbons",
            tagline: "Who watches the Watchmen?",
            synopsis: "In an alternate 1985 on the brink of nuclear war, the murder of a former government-sponsored vigilante pulls a fractured group of retired masked heroes into a conspiracy that challenges the morality of power itself.",
            whyRead: "The gold standard of comic storytelling—famous for its 9-panel grid precision, layered symbolism, and deconstruction of superhero mythology.",
            keyCharacters: ["Rorschach", "Doctor Manhattan", "Nite Owl", "Silk Spectre", "Ozymandias"],
            readingOrder: [
                "Complete Standalone: Watchmen #1–12 (no prior reading needed)",
                "Optional Later Epilogue: Doomsday Clock #1–12 (DC Rebirth crossover)"
            ],
            relatedIDs: ["v-for-vendetta", "dark-knight-returns", "kingdom-come"],
            wikipediaTitle: "Watchmen",
            coverPalette: (0xD9A404, 0x1A160A)
        ),
        WikiComicEntry(
            id: "batman-year-one",
            title: "Batman: Year One",
            category: .standalone,
            publisher: "DC Comics",
            era: "Post-Crisis Batman Origin Era",
            years: "1987",
            issueCount: "4 issues",
            creators: "Frank Miller · David Mazzucchelli",
            tagline: "Two men arrive in a corrupt Gotham—only one wears a cape.",
            synopsis: "A gritty, noir retelling of Bruce Wayne's first year fighting crime alongside newly transferred Lieutenant James Gordon as both struggle to survive a city owned by the mob and crooked cops.",
            whyRead: "Lean, atmospheric crime fiction with masterclass ink-and-wash artwork that defined modern Batman.",
            keyCharacters: ["Batman", "James Gordon", "Catwoman", "Harvey Dent", "Carmine Falcone"],
            readingOrder: [
                "Era Context: Post-Crisis DC relaunch (immediately after Crisis on Infinite Earths)",
                "Core Story: Batman #404–407 (collected as Batman: Year One)",
                "Direct Follow-Ups: Batman: The Man Who Laughs → Batman: The Long Halloween → Dark Victory"
            ],
            relatedIDs: ["dark-knight-returns", "daredevil-born-again", "batman-long-halloween"],
            wikipediaTitle: "Batman: Year One",
            coverPalette: (0x2B384B, 0x0E1218)
        ),
        WikiComicEntry(
            id: "dark-knight-returns",
            title: "Batman: The Dark Knight Returns",
            category: .standalone,
            publisher: "DC Comics",
            era: "Elseworlds / Alternate Future (Earth-31)",
            years: "1986",
            issueCount: "4 prestige issues",
            creators: "Frank Miller · Klaus Janson · Lynn Varley",
            tagline: "A 55-year-old Bruce Wayne puts the cowl back on one last time.",
            synopsis: "Ten years after retiring, an aging Bruce Wayne watches Gotham rot under a ruthless street gang called the Mutants—forcing the Dark Knight out of retirement and onto a collision course with the Joker and Superman.",
            whyRead: "Revolutionized superhero comics with jagged pacing, satirical TV news choruses, and operatic action.",
            keyCharacters: ["Batman", "Carrie Kelley", "Superman", "The Joker", "Two-Face"],
            readingOrder: [
                "Complete Standalone: Batman: The Dark Knight Returns #1–4 (alternate future, no prerequisites)",
                "Optional Prequel Context: Batman: Year One shares Frank Miller's vision of Bruce Wayne"
            ],
            relatedIDs: ["batman-year-one", "watchmen", "kingdom-come"],
            wikipediaTitle: "The Dark Knight Returns",
            coverPalette: (0x1B2B4A, 0x0A0E16)
        ),
        WikiComicEntry(
            id: "all-star-superman",
            title: "All-Star Superman",
            category: .standalone,
            publisher: "DC Comics",
            era: "Standalone Elseworlds Tribute",
            years: "2005–2008",
            issueCount: "12 issues",
            creators: "Grant Morrison · Frank Quitely",
            tagline: "Twelve mythic labors of a dying god who chose to be kind.",
            synopsis: "Overdosed on solar radiation in a trap set by Lex Luthor, Superman has one year left to live. He spends his final days fulfilling impossible quests, revealing his heart to Lois Lane, and leaving the world brighter than he found it.",
            whyRead: "Widely regarded as the definitive Superman story—joyful, inventive, deeply humane, and gorgeously drawn.",
            keyCharacters: ["Superman", "Lois Lane", "Lex Luthor", "Jimmy Olsen", "Bizarro"],
            readingOrder: [
                "Complete Standalone: All-Star Superman #1–12 (outside main DC continuity, zero prerequisites)"
            ],
            relatedIDs: ["superman-red-son", "kingdom-come", "silver-surfer-requiem"],
            wikipediaTitle: "All-Star Superman",
            coverPalette: (0x1E6FD9, 0x10274D)
        ),
        WikiComicEntry(
            id: "kingdom-come",
            title: "Kingdom Come",
            category: .standalone,
            publisher: "DC Comics",
            era: "Elseworlds Future (Earth-22)",
            years: "1996",
            issueCount: "4 prestige issues",
            creators: "Mark Waid · Alex Ross",
            tagline: "When the old gods return to judge a reckless new generation.",
            synopsis: "Seen through the eyes of an aging minister guided by the Spectre, a retired Superman returns to rein in an amoral generation of reckless superhumans—sparking an apocalyptic clash with Batman's resistance and Lex Luthor's cabal.",
            whyRead: "Fully painted photorealistic gouache art paired with a timeless meditation on heroism and restraint.",
            keyCharacters: ["Superman", "Batman", "Wonder Woman", "Shazam", "Norman McCay"],
            readingOrder: [
                "Complete Standalone: Kingdom Come #1–4 (self-contained painted epic)",
                "Optional Follow-Up: Justice Society of America: Thy Kingdom Come (ties Earth-22 into main DC)"
            ],
            relatedIDs: ["marvels", "all-star-superman", "watchmen"],
            wikipediaTitle: "Kingdom Come (comics)",
            coverPalette: (0x9C1F1F, 0x1E0D0D)
        ),
        WikiComicEntry(
            id: "marvels",
            title: "Marvels",
            category: .standalone,
            publisher: "Marvel Comics",
            era: "Silver/Golden Age Marvel History (1939–1974)",
            years: "1994",
            issueCount: "4 prestige issues",
            creators: "Kurt Busiek · Alex Ross",
            tagline: "The golden age of superheroes seen from street level.",
            synopsis: "Photojournalist Phil Sheldon chronicles the rise of Marvel's heroes from 1939 to 1974—witnessing the Human Torch, Galactus's arrival, mutant persecution, and Gwen Stacy's tragedy through ordinary human eyes.",
            whyRead: "Breathtaking painted art that makes the Marvel Universe feel awe-inspiring, fragile, and real.",
            keyCharacters: ["Phil Sheldon", "Spider-Man", "Fantastic Four", "X-Men", "Galactus"],
            readingOrder: [
                "Complete Standalone: Marvels #0–4 (chronicles early Fantastic Four, X-Men, Avengers & Spider-Man from street level)",
                "Optional Companion: Marvels: Eye of the Camera #1–6"
            ],
            relatedIDs: ["kingdom-come", "spider-man-blue", "x-men-god-loves"],
            wikipediaTitle: "Marvels",
            coverPalette: (0xB32821, 0x221010)
        ),
        WikiComicEntry(
            id: "daredevil-born-again",
            title: "Daredevil: Born Again",
            category: .standalone,
            publisher: "Marvel Comics",
            era: "Classic 1980s Daredevil (Frank Miller Era)",
            years: "1986",
            issueCount: "7 issues",
            creators: "Frank Miller · David Mazzucchelli",
            tagline: "A man without hope is a man without fear.",
            synopsis: "After Karen Page sells Matt Murdock's secret identity, Wilson Fisk systematically dismantles every piece of Matt's career, home, and sanity—leaving Daredevil to climb back from rock bottom.",
            whyRead: "One of Marvel's greatest character studies, balancing relentless psychological tension with transcendent resilience.",
            keyCharacters: ["Daredevil", "Kingpin", "Karen Page", "Ben Urich", "Captain America"],
            readingOrder: [
                "Optional Context: Daredevil #168–191 (Frank Miller's earlier Elektra & Kingpin run)",
                "Core Story: Daredevil #227–233 (collected as Born Again — reads cleanly on its own)",
                "Later Spiritual Successor: Daredevil by Bendis & Maleev"
            ],
            relatedIDs: ["batman-year-one", "spider-man-blue", "the-vision"],
            wikipediaTitle: "Born Again (comics)",
            coverPalette: (0x8F1818, 0x1A0B0B)
        ),
        WikiComicEntry(
            id: "spider-man-blue",
            title: "Spider-Man: Blue",
            category: .standalone,
            publisher: "Marvel Comics",
            era: "Marvel Color Series · Silver Age Retelling",
            years: "2002–2003",
            issueCount: "6 issues",
            creators: "Jeph Loeb · Tim Sale",
            tagline: "Peter Parker records a Valentine's Day tape to the love he lost.",
            synopsis: "Looking back on his college days fighting the Green Goblin, Rhino, and Kraven, Peter Parker reflects on how he and Gwen Stacy fell in love—and why he still misses her every Valentine's Day.",
            whyRead: "Warm, bittersweet, and instantly accessible; Tim Sale's expressive brushwork brings classic Spider-Man to life.",
            keyCharacters: ["Spider-Man", "Gwen Stacy", "Mary Jane Watson", "Harry Osborn", "Green Goblin"],
            readingOrder: [
                "Complete Standalone: Spider-Man: Blue #1–6 (revisits Amazing Spider-Man #40–48 & Gwen Stacy era)",
                "Companion Color Books: Daredevil: Yellow, Hulk: Gray, Captain America: White"
            ],
            relatedIDs: ["ultimate-spider-man", "marvels", "batman-long-halloween"],
            wikipediaTitle: "Spider-Man: Blue",
            coverPalette: (0x2458A6, 0x0C1A33)
        ),
        WikiComicEntry(
            id: "batman-long-halloween",
            title: "Batman: The Long Halloween",
            category: .standalone,
            publisher: "DC Comics",
            era: "Early-Career Post-Crisis Batman Era",
            years: "1996–1997",
            issueCount: "13 issues",
            creators: "Jeph Loeb · Tim Sale",
            tagline: "One murder every holiday. One year to save Harvey Dent.",
            synopsis: "Early in Batman's career, a mysterious killer named Holiday murders Gotham's mob figures once a month on major holidays while Batman, Gordon, and District Attorney Harvey Dent race to unmask the culprit.",
            whyRead: "A gripping year-long noir mystery that directly inspired Christopher Nolan's The Dark Knight.",
            keyCharacters: ["Batman", "Harvey Dent", "James Gordon", "Catwoman", "Calendar Man"],
            readingOrder: [
                "Before: Batman: Year One (Year 1) → Batman: The Man Who Laughs",
                "Core Story: Batman: The Long Halloween #1–13 (Year 2–3)",
                "Direct Sequel: Batman: Dark Victory #0–13 (Dick Grayson's Robin origin) & Catwoman: When in Rome"
            ],
            relatedIDs: ["batman-year-one", "spider-man-blue", "dark-knight-returns"],
            wikipediaTitle: "Batman: The Long Halloween",
            coverPalette: (0xC4581B, 0x1A100B)
        ),
        WikiComicEntry(
            id: "the-vision",
            title: "The Vision",
            category: .standalone,
            publisher: "Marvel Comics",
            era: "All-New, All-Different Marvel (Post-Secret Wars 2015)",
            years: "2015–2016",
            issueCount: "12 issues",
            creators: "Tom King · Gabriel Hernandez Walta",
            tagline: "An Avenger builds a suburban family—and tragedy moves in next door.",
            synopsis: "Determined to experience normal human life, the synthezoid Vision creates a wife and two teenage twins and moves to suburban Virginia, where a single violent secret unravels their dream into Greek tragedy.",
            whyRead: "Eerie, literary, and hauntingly human—a modern Marvel masterpiece that needs zero prior continuity.",
            keyCharacters: ["Vision", "Virginia", "Viv Vision", "Vin Vision", "Scarlet Witch"],
            readingOrder: [
                "Era Context: Set during All-New, All-Different Marvel, but 100% self-contained",
                "Core Story: The Vision (2015) #1–12 (complete standalone)",
                "Aftermath: Viv Vision joins the Champions (2016)"
            ],
            relatedIDs: ["mister-miracle", "daredevil-born-again", "immortal-hulk"],
            wikipediaTitle: "Vision (2015 comic book)",
            coverPalette: (0x1D6B53, 0x121A17)
        ),
        WikiComicEntry(
            id: "mister-miracle",
            title: "Mister Miracle",
            category: .standalone,
            publisher: "DC Comics",
            era: "DC Rebirth Era · Standalone New Gods Study",
            years: "2017–2019",
            issueCount: "12 issues",
            creators: "Tom King · Mitch Gerads",
            tagline: "The world's greatest escape artist tries to escape his own mind.",
            synopsis: "Scott Free can escape any death trap in the cosmos—except depression, parenthood, and a surreal cosmic war between New Genesis and Darkseid's Apokolips where reality itself feels slightly out of sync.",
            whyRead: "Uses a tight 9-panel grid and glitching color aesthetics to blend Kirby cosmic mythology with raw domestic intimacy.",
            keyCharacters: ["Scott Free", "Big Barda", "Oberon", "Orion", "Darkseid"],
            readingOrder: [
                "Complete Standalone: Mister Miracle (2017) #1–12 (no prior Fourth World reading required)",
                "Optional Classic Roots: Jack Kirby's Fourth World / Mister Miracle (1971)"
            ],
            relatedIDs: ["the-vision", "watchmen", "daytripper"],
            wikipediaTitle: "Mister Miracle (2017 comic book)",
            coverPalette: (0xB8292F, 0x141726)
        ),
        WikiComicEntry(
            id: "v-for-vendetta",
            title: "V for Vendetta",
            category: .standalone,
            publisher: "DC / Vertigo",
            era: "Standalone Dystopian Graphic Novel",
            years: "1982–1989",
            issueCount: "10 issues",
            creators: "Alan Moore · David Lloyd",
            tagline: "Beneath this mask there is an idea—and ideas are bulletproof.",
            synopsis: "In a bleak fascist Britain following nuclear war, a theatrical anarchist wearing a Guy Fawkes mask rescues young Evey Hammond and launches a symphony of sabotage against the regime.",
            whyRead: "Stark chiaroscuro art and razor-sharp political drama that cemented the graphic novel as serious literature.",
            keyCharacters: ["V", "Evey Hammond", "Inspector Eric Finch", "Adam Susan"],
            readingOrder: [
                "Complete Standalone: V for Vendetta #1–10 (complete single-volume graphic novel)"
            ],
            relatedIDs: ["watchmen", "maus", "persepolis"],
            wikipediaTitle: "V for Vendetta",
            coverPalette: (0x7A1616, 0x121012)
        ),
        WikiComicEntry(
            id: "maus",
            title: "Maus",
            category: .standalone,
            publisher: "Pantheon Books",
            era: "Standalone Historical Graphic Memoir",
            years: "1980–1991",
            issueCount: "2 volumes",
            creators: "Art Spiegelman",
            tagline: "A survivor's tale of history, memory, and inherited trauma.",
            synopsis: "Cartoonist Art Spiegelman interviews his father Vladek about surviving Nazi-occupied Poland and Auschwitz, portraying Jews as mice and Nazis as cats while honestly confronting their strained father-son relationship.",
            whyRead: "The first graphic novel to win a Pulitzer Prize—essential reading in both history and sequential art.",
            keyCharacters: ["Vladek Spiegelman", "Art Spiegelman", "Anja Spiegelman", "Mala"],
            readingOrder: [
                "Vol. 1: Maus I — My Father Bleeds History",
                "Vol. 2: Maus II — And Here My Troubles Began (complete edition)"
            ],
            relatedIDs: ["persepolis", "v-for-vendetta", "daytripper"],
            wikipediaTitle: "Maus",
            coverPalette: (0x5A4E43, 0x171412)
        ),
        WikiComicEntry(
            id: "persepolis",
            title: "Persepolis",
            category: .standalone,
            publisher: "Pantheon Books",
            era: "Standalone Autobiographical Graphic Novel",
            years: "2000–2003",
            issueCount: "2 volumes",
            creators: "Marjane Satrapi",
            tagline: "Coming of age in Tehran during the Islamic Revolution.",
            synopsis: "Through bold black-and-white woodcut-style drawings, Marjane Satrapi recounts her spirited childhood in revolutionary Iran, her teenage years in Europe, and her search for identity and freedom.",
            whyRead: "Witty, fearless, and unforgettable—proving how minimalist black-and-white panels can carry immense emotional power.",
            keyCharacters: ["Marjane Satrapi", "Ebi Satrapi", "Taji Satrapi", "Uncle Anoosh"],
            readingOrder: [
                "Vol. 1: Persepolis — The Story of a Childhood",
                "Vol. 2: Persepolis 2 — The Story of a Return (collected as The Complete Persepolis)"
            ],
            relatedIDs: ["maus", "v-for-vendetta", "daytripper"],
            wikipediaTitle: "Persepolis (comics)",
            coverPalette: (0x3D3E45, 0x121215)
        ),
        WikiComicEntry(
            id: "daytripper",
            title: "Daytripper",
            category: .standalone,
            publisher: "DC / Vertigo",
            era: "Standalone Literary Graphic Novel (Vertigo)",
            years: "2010",
            issueCount: "10 issues",
            creators: "Fábio Moon · Gabriel Bá",
            tagline: "Every chapter ends with Brás's death—at a different age of his life.",
            synopsis: "Obituary writer Brás de Oliva Domingos dreams of writing his own novel in Brazil. Each issue captures a pivotal day at a different stage of his life—love, friendship, fatherhood, loss—ending at the exact moment it could all stop.",
            whyRead: "Luminous watercolor art and a deeply moving celebration of what makes ordinary days sacred.",
            keyCharacters: ["Brás de Oliva Domingos", "Jorge", "Ana", "Benedito"],
            readingOrder: [
                "Complete Standalone: Daytripper #1–10 (self-contained 10-chapter graphic novel)"
            ],
            relatedIDs: ["maus", "mister-miracle", "the-sandman"],
            wikipediaTitle: "Daytripper (comics)",
            coverPalette: (0x1B7888, 0x0D1E26)
        ),
        WikiComicEntry(
            id: "superman-red-son",
            title: "Superman: Red Son",
            category: .standalone,
            publisher: "DC Comics",
            era: "DC Elseworlds (Earth-30)",
            years: "2003",
            issueCount: "3 prestige issues",
            creators: "Mark Millar · Dave Johnson · Kilian Plunkett",
            tagline: "What if Superman's rocket landed twelve hours earlier—in Soviet Ukraine?",
            synopsis: "Raised on a Ukrainian collective farm, Superman becomes the champion of the USSR while Lex Luthor leads American resistance, reimagining Batman, Wonder Woman, and Brainiac across a fifty-year Cold War epic.",
            whyRead: "Sharp geopolitical satire with a jaw-dropping final twist that ties the entire mythos into a perfect loop.",
            keyCharacters: ["Superman", "Lex Luthor", "Lois Luthor", "Batman", "Brainiac"],
            readingOrder: [
                "Complete Standalone: Superman: Red Son #1–3 (alternate-history Cold War graphic novel)"
            ],
            relatedIDs: ["all-star-superman", "kingdom-come", "watchmen"],
            wikipediaTitle: "Superman: Red Son",
            coverPalette: (0xA81D1D, 0x1E0D0D)
        ),
        WikiComicEntry(
            id: "x-men-god-loves",
            title: "X-Men: God Loves, Man Kills",
            category: .standalone,
            publisher: "Marvel Comics",
            era: "Claremont Era X-Men (1980s)",
            years: "1982",
            issueCount: "1 graphic novel",
            creators: "Chris Claremont · Brent Anderson",
            tagline: "The X-Men and Magneto face a zealot's crusade against all mutants.",
            synopsis: "When charismatic televangelist William Stryker launches a violent anti-mutant purge and kidnaps Professor Xavier, the X-Men are forced into an uneasy alliance with their greatest foe, Magneto.",
            whyRead: "The sharpest single-volume crystallization of the X-Men's civil rights allegory, directly inspiring X2.",
            keyCharacters: ["Wolverine", "Storm", "Cyclops", "Magneto", "Professor X"],
            readingOrder: [
                "Era Context: Set during Chris Claremont's Uncanny X-Men run (~#160s), fully standalone",
                "Core Story: Marvel Graphic Novel #5 — X-Men: God Loves, Man Kills"
            ],
            relatedIDs: ["uncanny-x-men", "house-of-m", "age-of-apocalypse"],
            wikipediaTitle: "X-Men: God Loves, Man Kills",
            coverPalette: (0x7D2D6E, 0x160C1C)
        ),
        WikiComicEntry(
            id: "silver-surfer-requiem",
            title: "Silver Surfer: Requiem",
            category: .standalone,
            publisher: "Marvel Comics",
            era: "Marvel Knights · Out-of-Continuity Standalone",
            years: "2007",
            issueCount: "4 issues",
            creators: "J. Michael Straczynski · Esad Ribić",
            tagline: "The sentinel of the spaceways makes one final voyage home.",
            synopsis: "Discovering that the Power Cosmic is finally failing and his metallic coating is decaying, Norrin Radd spends his final days offering peace to Earth, saying goodbye to friends, and returning to Zenn-La.",
            whyRead: "Esad Ribić's lush painted pages elevate this quiet cosmic farewell into pure visual poetry.",
            keyCharacters: ["Silver Surfer", "Spider-Man", "Doctor Strange", "Fantastic Four", "Galactus"],
            readingOrder: [
                "Complete Standalone: Silver Surfer: Requiem #1–4 (self-contained cosmic farewell)"
            ],
            relatedIDs: ["secret-wars-2015", "all-star-superman", "annihilation"],
            wikipediaTitle: "Silver Surfer: Requiem",
            coverPalette: (0x3F6A9C, 0x0E1624)
        ),

        // ============================================================
        // EVENT BOOKS & CROSSOVERS (16)
        // ============================================================
        WikiComicEntry(
            id: "secret-wars-2015",
            title: "Secret Wars (2015)",
            category: .event,
            publisher: "Marvel Comics",
            era: "Hickman Multiverse Saga Finale (2009–2015)",
            years: "2015–2016",
            issueCount: "9 issues",
            creators: "Jonathan Hickman · Esad Ribić",
            tagline: "The multiverse is dead. Long live Battleworld.",
            synopsis: "When the final incursion destroys the Marvel Multiverse, Victor von Doom salvages fragments of dead realities into a patchwork planet called Battleworld—where he rules as God Emperor until lifeboat survivors from Earth-616 awaken.",
            whyRead: "The breathtaking climax of Jonathan Hickman's multi-year Avengers and Fantastic Four saga, painted like an epic fantasy.",
            keyCharacters: ["Doctor Doom", "Mister Fantastic", "Black Panther", "Sheriff Strange", "Molecule Man"],
            readingOrder: [
                "Foundational Lead-In: Fantastic Four / FF by Jonathan Hickman (2009–2012)",
                "Direct Saga Build-Up: Avengers (2012) #1–44 & New Avengers (2013) #1–33 (incl. Infinity & Time Runs Out)",
                "Main Event: Secret Wars (2015) #1–9 (core story; Battleworld tie-ins are optional)",
                "Aftermath: Rebuilds Earth-616 and launches All-New, All-Different Marvel (2015)"
            ],
            relatedIDs: ["hickman-avengers", "secret-wars-1984", "silver-surfer-requiem"],
            wikipediaTitle: "Secret Wars (2015 comic book)",
            coverPalette: (0xB84A1B, 0x16121A)
        ),
        WikiComicEntry(
            id: "infinity-gauntlet",
            title: "The Infinity Gauntlet",
            category: .event,
            publisher: "Marvel Comics",
            era: "Marvel Cosmic · Classic Infinity Trilogy (Part 1)",
            years: "1991",
            issueCount: "6 issues",
            creators: "Jim Starlin · George Pérez · Ron Lim",
            tagline: "With a snap of his fingers, half the universe vanishes.",
            synopsis: "Wielding all six Infinity Gems to impress Lady Death, the Mad Titan Thanos erases half of all life in the cosmos—forcing Adam Warlock, Silver Surfer, and Earth's surviving heroes into a desperate cosmic assault.",
            whyRead: "The foundational cosmic Marvel event and the direct blueprint for Avengers: Infinity War and Endgame.",
            keyCharacters: ["Thanos", "Adam Warlock", "Silver Surfer", "Doctor Strange", "Mephisto"],
            readingOrder: [
                "Direct Prelude: Silver Surfer (1987) #34–38 → The Thanos Quest #1–2",
                "Main Event: The Infinity Gauntlet #1–6 (optional tie-ins: Silver Surfer #51–59, Doctor Strange #31–36)",
                "Direct Sequels: The Infinity War (1992) → The Infinity Crusade (1993)"
            ],
            relatedIDs: ["annihilation", "secret-wars-1984", "secret-wars-2015"],
            wikipediaTitle: "The Infinity Gauntlet",
            coverPalette: (0x7B2FA8, 0x160B24)
        ),
        WikiComicEntry(
            id: "crisis-on-infinite-earths",
            title: "Crisis on Infinite Earths",
            category: .event,
            publisher: "DC Comics",
            era: "DC Crisis Saga · Pre-Crisis → Post-Crisis Reboot",
            years: "1985–1986",
            issueCount: "12 issues",
            creators: "Marv Wolfman · George Pérez",
            tagline: "Worlds will live, worlds will die, and the DC Universe will never be the same.",
            synopsis: "A wave of antimatter unleashed by the Anti-Monitor devours parallel universes across DC's multiverse, uniting every hero and villain from every Earth in an unprecedented battle for existence.",
            whyRead: "Invented the modern superhero line-wide crossover event, packed with George Pérez's astonishing cast-of-thousands detail.",
            keyCharacters: ["The Monitor", "Anti-Monitor", "The Flash (Barry Allen)", "Supergirl", "Pariah"],
            readingOrder: [
                "Era Context: Unites DC's Pre-Crisis Multiverse (Earth-1, Earth-2, Earth-4, Earth-S, Earth-X)",
                "Main Event: Crisis on Infinite Earths #1–12",
                "Aftermath: Launches Post-Crisis DC (Batman: Year One, Man of Steel); direct sequel is Infinite Crisis (2005)"
            ],
            relatedIDs: ["infinite-crisis", "final-crisis", "flashpoint"],
            wikipediaTitle: "Crisis on Infinite Earths",
            coverPalette: (0xA82330, 0x180C18)
        ),
        WikiComicEntry(
            id: "civil-war",
            title: "Civil War",
            category: .event,
            publisher: "Marvel Comics",
            era: "Bendis Avengers Era · Registration Crisis",
            years: "2006–2007",
            issueCount: "7 issues",
            creators: "Mark Millar · Steve McNiven",
            tagline: "Whose side are you on?",
            synopsis: "After a televised tragedy in Stamford, the US government passes the Superhuman Registration Act. Iron Man champions accountability while Captain America leads an underground rebellion—tearing friends and teams apart.",
            whyRead: "Blockbuster widescreen art and an ideological clash that reshaped Marvel's status quo for a decade.",
            keyCharacters: ["Iron Man", "Captain America", "Spider-Man", "Mister Fantastic", "Sue Storm"],
            readingOrder: [
                "Era Lead-In: Avengers Disassembled (2004) → House of M (2005) → Road to Civil War",
                "Main Event: Civil War #1–7 (key tie-ins: Amazing Spider-Man #529–538, Civil War: Front Line #1–11)",
                "Immediate Fallout: Captain America #25 (Death of Cap) & The Initiative era",
                "Next Major Event: Secret Invasion (2008) → Dark Reign → Siege (2010)"
            ],
            relatedIDs: ["siege", "world-war-hulk", "house-of-m"],
            wikipediaTitle: "Civil War (comics)",
            coverPalette: (0x1D4E89, 0x291114)
        ),
        WikiComicEntry(
            id: "house-of-m",
            title: "House of M",
            category: .event,
            publisher: "Marvel Comics",
            era: "Bendis Avengers Era · Mutant Decimation Catalyst",
            years: "2005",
            issueCount: "8 issues",
            creators: "Brian Michael Bendis · Olivier Coipel",
            tagline: "No more mutants.",
            synopsis: "Overwhelmed by grief, the Scarlet Witch rewrites reality into a utopia ruled by Magneto where mutants are the dominant species—until Wolverine wakes up remembering the real world and leads a strike to restore it.",
            whyRead: "Fast-paced alternate-reality intrigue leading to three words that changed X-Men history forever.",
            keyCharacters: ["Scarlet Witch", "Magneto", "Wolverine", "Layla Miller", "Spider-Man"],
            readingOrder: [
                "Direct Prelude: Avengers Disassembled (2004) & Excalibur #13–14",
                "Main Event: House of M #1–8",
                "X-Men Fallout: Decimation → Messiah Complex → Second Coming → Avengers vs. X-Men (2012)",
                "Avengers Fallout: Leads directly into Civil War (2006)"
            ],
            relatedIDs: ["x-men-god-loves", "civil-war", "age-of-apocalypse"],
            wikipediaTitle: "House of M",
            coverPalette: (0xA6192E, 0x1F0D12)
        ),
        WikiComicEntry(
            id: "annihilation",
            title: "Annihilation",
            category: .event,
            publisher: "Marvel Comics",
            era: "Abnett & Lanning Marvel Cosmic Saga (Act 1)",
            years: "2006–2007",
            issueCount: "6 issues + prologues",
            creators: "Keith Giffen · Andrea Di Vito · Dan Abnett",
            tagline: "An unstoppable armada pours out of the Negative Zone.",
            synopsis: "Annihilus unleashes the Annihilation Wave, obliterating Xandar and conquering the cosmos. Outgunned survivors—Nova, Star-Lord, Drax, Gamora, and Ronan—band together in a gritty space-opera war.",
            whyRead: "Reignited Marvel Cosmic and directly gave birth to the modern Guardians of the Galaxy.",
            keyCharacters: ["Nova (Richard Rider)", "Star-Lord", "Drax", "Annihilus", "Silver Surfer"],
            readingOrder: [
                "Prelude: Drax the Destroyer #1–4 → Annihilation: Prologue #1",
                "Core Minis: Annihilation: Nova, Silver Surfer, Super-Skrull, and Ronan (#1–4 each)",
                "Main Event: Annihilation #1–6 → Heralds of Galactus #1–2",
                "Direct Sequel: Annihilation: Conquest (2007)"
            ],
            relatedIDs: ["infinity-gauntlet", "silver-surfer-requiem", "secret-wars-2015"],
            wikipediaTitle: "Annihilation (comics)",
            coverPalette: (0x1F7A4C, 0x0B1A15)
        ),
        WikiComicEntry(
            id: "flashpoint",
            title: "Flashpoint",
            category: .event,
            publisher: "DC Comics",
            era: "End of Post-Crisis DC → The New 52 Reboot",
            years: "2011",
            issueCount: "5 issues",
            creators: "Geoff Johns · Andy Kubert",
            tagline: "One act of love broke time itself.",
            synopsis: "Barry Allen wakes up in a fractured timeline without his powers: his mother is alive, Thomas Wayne is a ruthless Batman, and Wonder Woman's Amazons and Aquaman's Atlanteans are destroying Europe in total war.",
            whyRead: "A tight, emotional time-travel thriller that launched DC's New 52 era and inspired countless adaptations.",
            keyCharacters: ["The Flash (Barry Allen)", "Thomas Wayne (Batman)", "Reverse-Flash", "Cyborg", "Wonder Woman"],
            readingOrder: [
                "Direct Prelude: The Flash: Rebirth (2009) → The Flash (2010) #1–12 (Road to Flashpoint)",
                "Main Event: Flashpoint #1–5 (standout tie-in: Batman: Knight of Vengeance #1–3)",
                "Aftermath: Reboots the DC Universe into The New 52 (Justice League #1, Batman: Court of Owls)"
            ],
            relatedIDs: ["crisis-on-infinite-earths", "blackest-night", "infinite-crisis"],
            wikipediaTitle: "Flashpoint (comics)",
            coverPalette: (0xC92828, 0x261B0A)
        ),
        WikiComicEntry(
            id: "blackest-night",
            title: "Blackest Night",
            category: .event,
            publisher: "DC Comics",
            era: "Geoff Johns Green Lantern Saga (Post-Sinestro Corps War)",
            years: "2009–2010",
            issueCount: "8 issues",
            creators: "Geoff Johns · Ivan Reis",
            tagline: "The dead shall rise across the universe.",
            synopsis: "Black Power Rings descend upon graveyards across the DC Universe, resurrecting fallen heroes and villains as undead Black Lanterns—forcing Hal Jordan to unite all seven corps of the Emotional Spectrum.",
            whyRead: "Epic sci-fi horror spectacle with dazzling Ivan Reis artwork and huge emotional payoffs for Green Lantern fans.",
            keyCharacters: ["Hal Jordan", "Barry Allen", "Mera", "Sinestro", "Nekron"],
            readingOrder: [
                "Era Build-Up: Green Lantern: Rebirth → Sinestro Corps War (2007) → Rage of the Red Lanterns / Agent Orange",
                "Main Event: Blackest Night #0–8 interleaved with Green Lantern #43–52 & Green Lantern Corps #39–47",
                "Direct Follow-Up: Brightest Day (2010) → War of the Green Lanterns → New 52 Green Lantern"
            ],
            relatedIDs: ["flashpoint", "infinite-crisis", "dark-nights-metal"],
            wikipediaTitle: "Blackest Night",
            coverPalette: (0x1B8F4C, 0x090C10)
        ),
        WikiComicEntry(
            id: "age-of-apocalypse",
            title: "X-Men: Age of Apocalypse",
            category: .event,
            publisher: "Marvel Comics",
            era: "1990s X-Men Crossover Era",
            years: "1995",
            issueCount: "Event crossover",
            creators: "Scott Lobdell · Fabian Nicieza · Joe Madureira",
            tagline: "A world where Charles Xavier died before forming the X-Men.",
            synopsis: "When Legion accidentally kills Professor X in the past, the immortal tyrant Apocalypse conquers North America—leaving Magneto to lead a desperate, battle-scarred X-Men team in a dystopian timeline.",
            whyRead: "The boldest 1990s crossover ever attempted—Marvel halted its entire X-Men line for four months to live inside this alt-world.",
            keyCharacters: ["Magneto", "Apocalypse", "Blink", "Weapon X", "Bishop"],
            readingOrder: [
                "Direct Prelude: Legion Quest (Uncanny X-Men #320–321, X-Men #40–41)",
                "Opening Issue: X-Men: Alpha #1",
                "Core Minis: Astonishing X-Men, Amazing X-Men, Weapon X, Factor X, Generation Next (#1–4 each)",
                "Finale: X-Men: Omega #1 (restores Earth-616 timeline)"
            ],
            relatedIDs: ["uncanny-x-men", "house-of-m", "x-men-god-loves"],
            wikipediaTitle: "Age of Apocalypse",
            coverPalette: (0x8A286B, 0x160C1C)
        ),
        WikiComicEntry(
            id: "dark-nights-metal",
            title: "Dark Nights: Metal",
            category: .event,
            publisher: "DC Comics",
            era: "DC Rebirth · Snyder Metal Saga (Part 1)",
            years: "2017–2018",
            issueCount: "6 issues + one-shots",
            creators: "Scott Snyder · Greg Capullo",
            tagline: "Beneath the multiverse lies a realm of nightmares.",
            synopsis: "Batman uncovers a hidden Dark Multiverse forged from his worst fears, unleashing seven twisted Evil Batmen—led by the Batman Who Laughs—to drag the prime DC Earth down into darkness.",
            whyRead: "Unapologetically wild heavy-metal comic book spectacle packed with inventive horror designs.",
            keyCharacters: ["Batman", "The Batman Who Laughs", "Wonder Woman", "Hawkman", "Barbatos"],
            readingOrder: [
                "Background Run: Batman by Scott Snyder & Greg Capullo (#1–51)",
                "Direct Prelude: Dark Days: The Forge #1 → Dark Days: The Casting #1",
                "Main Event: Dark Nights: Metal #1–6 + The Batman Who Laughs & Evil Batman one-shots",
                "Direct Follow-Up: Justice League: No Justice → Justice League (2018) → Dark Nights: Death Metal (2020)"
            ],
            relatedIDs: ["blackest-night", "final-crisis", "dark-knight-returns"],
            wikipediaTitle: "Dark Nights: Metal",
            coverPalette: (0x4D5466, 0x0C0D12)
        ),
        WikiComicEntry(
            id: "world-war-hulk",
            title: "World War Hulk",
            category: .event,
            publisher: "Marvel Comics",
            era: "Post-Civil War / The Initiative Era",
            years: "2007",
            issueCount: "5 issues",
            creators: "Greg Pak · John Romita Jr.",
            tagline: "He was banished to space. Now he's back—and angrier than ever.",
            synopsis: "After the shuttle that exiled him explodes and destroys his new alien home and queen on Sakaar, an unstoppable gladiator Hulk returns to Manhattan to demand vengeance from Iron Man, Reed Richards, Doctor Strange, and Black Bolt.",
            whyRead: "Pure kinetic catharsis and coliseum-scale brawls following directly out of the beloved Planet Hulk arc.",
            keyCharacters: ["Hulk", "Iron Man", "Doctor Strange", "Sentry", "Korg"],
            readingOrder: [
                "Prelude: New Avengers: Illuminati (Hulk's exile) → Planet Hulk (Incredible Hulk #92–105)",
                "Main Event: World War Hulk #1–5 (key tie-ins: Incredible Hulk #106–111, WWH: X-Men)",
                "Aftermath: World War Hulk: Aftersmash → introduces Red Hulk (Hulk 2008) & Skaar"
            ],
            relatedIDs: ["immortal-hulk", "civil-war", "siege"],
            wikipediaTitle: "World War Hulk",
            coverPalette: (0x2A8A3E, 0x101C12)
        ),
        WikiComicEntry(
            id: "infinite-crisis",
            title: "Infinite Crisis",
            category: .event,
            publisher: "DC Comics",
            era: "DC Infinite Crisis / 52 Era (COIE Sequel)",
            years: "2005–2006",
            issueCount: "7 issues",
            creators: "Geoff Johns · Phil Jimenez · George Pérez",
            tagline: "Heroes from a lost era return to judge a cynical DC Universe.",
            synopsis: "Twenty years after Crisis on Infinite Earths, the surviving Earth-Two Superman, Superboy-Prime, and Alexander Luthor break out of paradise to reshape a darker modern Earth by force.",
            whyRead: "A love letter to DC history that weaves multiple blockbuster mysteries into a massive superhero reckoning.",
            keyCharacters: ["Superman", "Batman", "Wonder Woman", "Superboy-Prime", "Alexander Luthor"],
            readingOrder: [
                "Essential Context: Crisis on Infinite Earths (1985) → Identity Crisis (2004)",
                "Direct Lead-In: Countdown to Infinite Crisis → OMAC Project / Villains United / Day of Vengeance / Rann-Thanagar War",
                "Main Event: Infinite Crisis #1–7",
                "Immediate Follow-Up: 52 (weekly series) → Sinestro Corps War & Final Crisis"
            ],
            relatedIDs: ["crisis-on-infinite-earths", "final-crisis", "blackest-night"],
            wikipediaTitle: "Infinite Crisis",
            coverPalette: (0x24569E, 0x180F24)
        ),
        WikiComicEntry(
            id: "secret-wars-1984",
            title: "Secret Wars (1984)",
            category: .event,
            publisher: "Marvel Comics",
            era: "Bronze Age Marvel · First Line-Wide Event",
            years: "1984–1985",
            issueCount: "12 issues",
            creators: "Jim Shooter · Mike Zeck · Bob Layton",
            tagline: "Slay your enemies and all that you desire shall be yours!",
            synopsis: "An omnipotent cosmic entity known as the Beyonder teleports the Avengers, X-Men, Fantastic Four, Spider-Man, and Marvel's deadliest villains to an alien Battleworld to wage the ultimate war.",
            whyRead: "Classic Bronze Age popcorn fun—famous for introducing Spider-Man's black symbiote suit and Doctor Doom stealing cosmic godhood.",
            keyCharacters: ["Doctor Doom", "Spider-Man", "Captain America", "Magneto", "The Beyonder"],
            readingOrder: [
                "Era Context: Classic 1984 Marvel Universe (zero prerequisites needed)",
                "Main Event: Marvel Super Heroes Secret Wars #1–12",
                "Immediate Fallout: Amazing Spider-Man #252 (Black Suit / Venom origin) & She-Hulk joins Fantastic Four"
            ],
            relatedIDs: ["secret-wars-2015", "infinity-gauntlet", "king-in-black"],
            wikipediaTitle: "Secret Wars",
            coverPalette: (0xB83227, 0x1B1326)
        ),
        WikiComicEntry(
            id: "final-crisis",
            title: "Final Crisis",
            category: .event,
            publisher: "DC Comics",
            era: "Grant Morrison DC Crisis Trilogy Finale",
            years: "2008–2009",
            issueCount: "7 issues",
            creators: "Grant Morrison · J.G. Jones · Doug Mahnke",
            tagline: "The day evil won.",
            synopsis: "Darkseid falls through reality onto Earth and broadcasts the Anti-Life Equation across the planet, enslaving humanity as Superman, Batman, and the Flashes fight a metaphysical battle at the end of time.",
            whyRead: "Ambitious, puzzle-box cosmic sci-fi that rewards close reading and pushes superhero mythology to its mythic limits.",
            keyCharacters: ["Darkseid", "Superman", "Batman", "Barry Allen", "Mister Miracle"],
            readingOrder: [
                "Era Context: Follows Crisis on Infinite Earths (1985), Infinite Crisis (2005) & Seven Soldiers: Mister Miracle",
                "Main Event: DC Universe #0 → Final Crisis #1–3 → Superman Beyond #1–2 → Final Crisis: Submit → Final Crisis #4–7",
                "Aftermath: Batman: Battle for the Cowl → Batman & Robin (Morrison) & The Multiversity"
            ],
            relatedIDs: ["crisis-on-infinite-earths", "infinite-crisis", "mister-miracle"],
            wikipediaTitle: "Final Crisis",
            coverPalette: (0x8A1C24, 0x110C14)
        ),
        WikiComicEntry(
            id: "king-in-black",
            title: "King in Black",
            category: .event,
            publisher: "Marvel Comics",
            era: "Donny Cates Venom / Symbiote Saga Finale",
            years: "2020–2021",
            issueCount: "5 issues",
            creators: "Donny Cates · Ryan Stegman",
            tagline: "Darkness reigns when the god of the symbiotes arrives.",
            synopsis: "Knull—the ancient cosmic creator of Venom's symbiote race—engulfs Earth in living shadow with an army of symbiote dragons, pushing Eddie Brock to the brink to protect his son Dylan and the entire planet.",
            whyRead: "Metal-album energy, razor-sharp Ryan Stegman inks, and a triumphant character payoff for Eddie Brock.",
            keyCharacters: ["Venom (Eddie Brock)", "Knull", "Spider-Man", "Thor", "Dylan Brock"],
            readingOrder: [
                "Era Build-Up: Venom (2018) #1–15 (Rex / The Abyss) → Absolute Carnage #1–5 (2019)",
                "Direct Lead-In: Venom #21–30 (Venom Island & Venom Beyond)",
                "Main Event: King in Black #1–5 interleaved with Venom #31–35",
                "Aftermath: Sets up Al Ewing & Ram V's Venom (2021) cosmic run"
            ],
            relatedIDs: ["secret-wars-1984", "dark-nights-metal", "immortal-hulk"],
            wikipediaTitle: "King in Black",
            coverPalette: (0x8F151D, 0x0A0A0E)
        ),
        WikiComicEntry(
            id: "siege",
            title: "Siege",
            category: .event,
            publisher: "Marvel Comics",
            era: "Dark Reign Era Finale · Bendis Avengers Saga",
            years: "2010",
            issueCount: "4 issues",
            creators: "Brian Michael Bendis · Olivier Coipel",
            tagline: "Norman Osborn's Dark Reign ends at the gates of Asgard.",
            synopsis: "Manipulated by Loki, Norman Osborn leads his Dark Avengers and H.A.M.M.E.R. forces in an illegal invasion of floating Asgard—reuniting Captain America, Iron Man, and Thor for the first time since Civil War.",
            whyRead: "Fast, punchy, four-issue blockbuster catharsis that wraps up years of Marvel's Dark Reign storyline.",
            keyCharacters: ["Thor", "Norman Osborn", "Captain America", "Iron Man", "Sentry"],
            readingOrder: [
                "Era Arc: Avengers Disassembled (2004) → Civil War (2006) → Secret Invasion (2008) → Dark Reign (2008–2009)",
                "Dark Reign Build-Up: Dark Avengers #1–12, New Avengers #48–60, and Thor #600–606 (Asgard in Oklahoma)",
                "Direct Lead-In: Siege: The Cabal #1",
                "Main Event: Siege #1–4 (with Dark Avengers #13–16 & New Avengers #61–64)",
                "Aftermath: Ends Dark Reign and launches The Heroic Age (2010)"
            ],
            relatedIDs: ["secret-invasion", "civil-war", "house-of-m"],
            wikipediaTitle: "Siege (comics)",
            coverPalette: (0xB37A1E, 0x16141A)
        ),

        // ============================================================
        // RUNNING SERIES & ONGOING EPICS (16)
        // ============================================================
        WikiComicEntry(
            id: "the-sandman",
            title: "The Sandman",
            category: .series,
            publisher: "DC / Vertigo",
            era: "Classic Vertigo Flagship Era (1989–1996)",
            years: "1989–1996",
            issueCount: "75 issues",
            creators: "Neil Gaiman · Sam Kieth · Mike Dringenberg & more",
            tagline: "I will show you terror in a handful of dust.",
            synopsis: "After seventy years imprisoned by an occultist, Morpheus—the Lord of Dreams and one of the seven Endless—rebuilds his broken realm while weaving horror, Shakespeare, folklore, and human longing into one sweeping epic.",
            whyRead: "One of the most imaginative ongoing series in comics history, moving seamlessly from gothic horror to intimate fable.",
            keyCharacters: ["Dream (Morpheus)", "Death", "Delirium", "Lucifer", "Hob Gadling"],
            readingOrder: [
                "Early Arcs: Vol. 1 Preludes & Nocturnes → Vol. 2 The Doll's House → Vol. 4 Season of Mists",
                "Core Climax: Vol. 5 A Game of You → Vol. 7 Brief Lives → Vol. 9 The Kindly Ones → Vol. 10 The Wake (#1–75)",
                "Optional Prequel: The Sandman: Overture #1–6 (read AFTER #75)"
            ],
            relatedIDs: ["fables", "daytripper", "hellboy"],
            wikipediaTitle: "The Sandman (comic book)",
            coverPalette: (0x3D2E6B, 0x0C0A14)
        ),
        WikiComicEntry(
            id: "saga",
            title: "Saga",
            category: .series,
            publisher: "Image Comics",
            era: "Creator-Owned Image Ongoing (2012–present)",
            years: "2012–present",
            issueCount: "Ongoing (66+ issues)",
            creators: "Brian K. Vaughan · Fiona Staples",
            tagline: "Star Wars meets Romeo and Juliet—narrated by their newborn daughter.",
            synopsis: "Alana and Marko, two soldiers from opposite sides of a never-ending galactic war, fall in love and flee across bizarre worlds with their infant daughter Hazel while bounty hunters and royals hunt them down.",
            whyRead: "Vibrant, hilarious, heartbreaking, and wildly inventive—the defining modern creator-owned sci-fi fantasy epic.",
            keyCharacters: ["Alana", "Marko", "Hazel", "Prince Robot IV", "The Will"],
            readingOrder: [
                "First Half: Saga #1–54 (Vol. 1–9 / Compendium One)",
                "Second Half: Saga #55–ongoing (Vol. 10+)"
            ],
            relatedIDs: ["y-the-last-man", "invincible", "monstress"],
            wikipediaTitle: "Saga (comics)",
            coverPalette: (0xC24863, 0x1A1021)
        ),
        WikiComicEntry(
            id: "invincible",
            title: "Invincible",
            category: .series,
            publisher: "Image Comics",
            era: "Complete Creator-Owned Superhero Saga (2003–2018)",
            years: "2003–2018",
            issueCount: "144 issues",
            creators: "Robert Kirkman · Cory Walker · Ryan Ottley",
            tagline: "The best superhero comic in the universe—with real, permanent consequences.",
            synopsis: "Teenager Mark Grayson inherits superpowers from his alien father Omni-Man, only to discover a brutal secret that kicks off a fifteen-year coming-of-age saga across Earth and the Viltrumite Empire.",
            whyRead: "A complete beginning-to-end superhero epic where characters actually age, grow, suffer, and evolve.",
            keyCharacters: ["Mark Grayson", "Omni-Man", "Atom Eve", "Allen the Alien", "Thragg"],
            readingOrder: [
                "Compendium 1: Invincible #1–47 (Omni-Man & Angstrom Levy)",
                "Compendium 2: Invincible #48–96 (Invincible War, Conquest & Viltrumite War)",
                "Compendium 3: Invincible #97–144 (Robot's Empire & Thragg Finale)"
            ],
            relatedIDs: ["ultimate-spider-man", "saga", "east-of-west"],
            wikipediaTitle: "Invincible (comics)",
            coverPalette: (0xE0A81B, 0x10284A)
        ),
        WikiComicEntry(
            id: "uncanny-x-men",
            title: "Uncanny X-Men (Claremont Era)",
            category: .series,
            publisher: "Marvel Comics",
            era: "Bronze/Copper Age X-Men (Claremont 16-Year Run)",
            years: "1975–1991",
            issueCount: "180+ issues",
            creators: "Chris Claremont · Dave Cockrum · John Byrne · Paul Smith",
            tagline: "The 16-year soap-opera run that made the X-Men legends.",
            synopsis: "From the Dark Phoenix Saga and Days of Future Past to the Mutant Massacre and Inferno, Chris Claremont transformed a canceled team into Marvel's deepest, most beloved family of misfits.",
            whyRead: "Built virtually every iconic X-Men character arc—Wolverine, Storm, Magneto, Rogue, Kitty Pryde, and Jean Grey.",
            keyCharacters: ["Storm", "Wolverine", "Cyclops", "Jean Grey", "Kitty Pryde"],
            readingOrder: [
                "Act 1: Giant-Size X-Men #1 → Uncanny X-Men #94–143 (Dark Phoenix & Days of Future Past)",
                "Act 2: Uncanny X-Men #144–213 (Brood Saga, Paul Smith era, Mutant Massacre)",
                "Act 3: Uncanny X-Men #214–279 (Fall of the Mutants, Inferno, Muir Island Saga)"
            ],
            relatedIDs: ["x-men-god-loves", "age-of-apocalypse", "house-of-m"],
            wikipediaTitle: "Uncanny X-Men",
            coverPalette: (0xC9981A, 0x162138)
        ),
        WikiComicEntry(
            id: "hickman-avengers",
            title: "Avengers & New Avengers (Hickman)",
            category: .series,
            publisher: "Marvel Comics",
            era: "Marvel NOW! → Secret Wars Multiverse Saga",
            years: "2012–2015",
            issueCount: "82 issues",
            creators: "Jonathan Hickman · Jerome Opeña · Steve Epting",
            tagline: "Everything dies. The Illuminati face impossible choices.",
            synopsis: "Across two intertwined series, Captain America expands the Avengers into a planetary defense force while Black Panther, Reed Richards, Iron Man, and Namor secretly confront colliding parallel Earths.",
            whyRead: "Masterful long-form sci-fi architecture that builds steadily into Infinity, Time Runs Out, and Secret Wars (2015).",
            keyCharacters: ["Black Panther", "Iron Man", "Captain America", "Mister Fantastic", "Namor"],
            readingOrder: [
                "Optional Foundation: Fantastic Four / FF by Jonathan Hickman (2009–2012)",
                "Act 1–2: Avengers (2012) #1–23 interleaved with New Avengers (2013) #1–12 & Infinity #1–6",
                "Act 3: Avengers #24–44 & New Avengers #13–33 (Original Sin → Time Runs Out)",
                "Grand Finale: Secret Wars (2015) #1–9"
            ],
            relatedIDs: ["secret-wars-2015", "east-of-west", "annihilation"],
            wikipediaTitle: "Avengers (2012 comic book)",
            coverPalette: (0xB82C25, 0x141724)
        ),
        WikiComicEntry(
            id: "immortal-hulk",
            title: "The Immortal Hulk",
            category: .series,
            publisher: "Marvel Comics",
            era: "Marvel Fresh Start Era (2018–2021)",
            years: "2018–2021",
            issueCount: "50 issues",
            creators: "Al Ewing · Joe Bennett · Alex Ross (covers)",
            tagline: "Bruce Banner can die. The Hulk only wakes up at night.",
            synopsis: "Returning the Hulk to his gothic horror roots, Bruce Banner wanders small-town America as an unkillable nocturnal monster uncovering a cosmic mystery known as the Green Door.",
            whyRead: "A ferocious blend of body horror, philosophy, and psychological depth—widely hailed as the best Hulk run ever written.",
            keyCharacters: ["Bruce Banner / Devil Hulk", "Joe Fixit", "Jackie McGee", "Betty Ross", "The Leader"],
            readingOrder: [
                "Optional Context: Civil War II & Avengers: No Surrender (Bruce Banner's resurrection)",
                "Core Run: The Immortal Hulk #1–50 (complete self-contained 50-issue horror epic)",
                "Key One-Shots: Immortal Hulk: The Threshing Place & Time of Monsters"
            ],
            relatedIDs: ["world-war-hulk", "the-vision", "hellboy"],
            wikipediaTitle: "The Immortal Hulk",
            coverPalette: (0x1E8742, 0x0B140E)
        ),
        WikiComicEntry(
            id: "ultimate-spider-man",
            title: "Ultimate Spider-Man",
            category: .series,
            publisher: "Marvel Comics",
            era: "Ultimate Marvel Universe (Earth-1610)",
            years: "2000–2011",
            issueCount: "160 issues",
            creators: "Brian Michael Bendis · Mark Bagley · Sara Pichelli",
            tagline: "Classic teen Spider-Man modernized for a new century.",
            synopsis: "Reimagining Peter Parker's entire high-school journey from radioactive spider bite through Venom, the Clone Saga, and the rise of Miles Morales with razor-sharp dialogue and relentless momentum.",
            whyRead: "The single most accessible entry point into Spider-Man comics—bingeable from Issue #1 to the emotional finale.",
            keyCharacters: ["Peter Parker", "Mary Jane Watson", "Aunt May", "Miles Morales", "Green Goblin"],
            readingOrder: [
                "Peter Parker Era: Ultimate Spider-Man #1–133 → Ultimatum: Spider-Man Requiem #1–2",
                "Death of Spider-Man: Ultimate Comics Spider-Man #1–15 & #150–160",
                "Miles Morales Era: Ultimate Comics Spider-Man (2011) #1–28 → Cataclysm → Secret Wars (2015)"
            ],
            relatedIDs: ["spider-man-blue", "invincible", "marvels"],
            wikipediaTitle: "Ultimate Spider-Man",
            coverPalette: (0xC2232B, 0x13223D)
        ),
        WikiComicEntry(
            id: "y-the-last-man",
            title: "Y: The Last Man",
            category: .series,
            publisher: "DC / Vertigo",
            era: "2000s Vertigo Classic (Complete 60 Issues)",
            years: "2002–2008",
            issueCount: "60 issues",
            creators: "Brian K. Vaughan · Pia Guerra",
            tagline: "Every mammal with a Y chromosome dies in an instant—except two.",
            synopsis: "Amateur escape artist Yorick Brown and his capuchin monkey Ampersand become the last surviving males on Earth, escorted across a transformed world by secret Agent 355 and geneticist Dr. Allison Mann.",
            whyRead: "A smart, suspenseful road-trip drama that sticks the landing with one of comics' best endings.",
            keyCharacters: ["Yorick Brown", "Agent 355", "Dr. Allison Mann", "Ampersand"],
            readingOrder: [
                "Complete Sequential Run: Y: The Last Man #1–60 (Vol. 1 Unmanned through Vol. 10 Whys and Wherefores)"
            ],
            relatedIDs: ["saga", "preacher", "transmetropolitan"],
            wikipediaTitle: "Y: The Last Man",
            coverPalette: (0xA86B1D, 0x1C140B)
        ),
        WikiComicEntry(
            id: "preacher",
            title: "Preacher",
            category: .series,
            publisher: "DC / Vertigo",
            era: "1990s Vertigo Classic (Complete 66 Issues)",
            years: "1995–2000",
            issueCount: "66 issues",
            creators: "Garth Ennis · Steve Dillon",
            tagline: "A Texas preacher hits the road to hold God accountable.",
            synopsis: "Possessed by a supernatural entity called Genesis that gives him the Voice of Command, disillusioned preacher Jesse Custer teams up with his ex-girlfriend Tulip and Irish vampire Cassidy on a wild cross-country quest.",
            whyRead: "Irreverent, fiercely loyal, and unforgettable—equal parts Western, road movie, and supernatural thriller.",
            keyCharacters: ["Jesse Custer", "Tulip O'Hare", "Cassidy", "Saint of Killers"],
            readingOrder: [
                "Complete Sequential Run: Preacher #1–66 (Books 1–6, including Saint of Killers & Cassidy specials)"
            ],
            relatedIDs: ["y-the-last-man", "transmetropolitan", "hellboy"],
            wikipediaTitle: "Preacher (comics)",
            coverPalette: (0x9C3D1A, 0x1A0F0A)
        ),
        WikiComicEntry(
            id: "hellboy",
            title: "Hellboy",
            category: .series,
            publisher: "Dark Horse Comics",
            era: "Mignolaverse Core Saga (Dark Horse)",
            years: "1994–2016",
            issueCount: "12+ story arcs",
            creators: "Mike Mignola",
            tagline: "A demon summoned to end the world decides to fight monsters instead.",
            synopsis: "Raised by a kindly professor after being pulled from hell in 1944, paranormal investigator Hellboy battles Lovecraftian beasts, Baba Yaga, and ancient folklore while defying his apocalyptic destiny.",
            whyRead: "Mike Mignola's stark shadows, folkloric atmosphere, and dry deadpan humor created one of comics' purest visual styles.",
            keyCharacters: ["Hellboy", "Abe Sapien", "Liz Sherman", "Professor Bruttenholm"],
            readingOrder: [
                "Core Arcs: Seed of Destruction → Wake the Devil → The Chained Coffin → Conqueror Worm",
                "Endgame: Darkness Calls → The Wild Hunt → The Storm and the Fury → Hellboy in Hell #1–10",
                "Optional Spin-Off: B.P.R.D.: Plague of Frogs → Hell on Earth"
            ],
            relatedIDs: ["the-sandman", "immortal-hulk", "something-is-killing"],
            wikipediaTitle: "Hellboy",
            coverPalette: (0xB0221C, 0x140B0B)
        ),
        WikiComicEntry(
            id: "transmetropolitan",
            title: "Transmetropolitan",
            category: .series,
            publisher: "DC / Vertigo",
            era: "Late-90s Vertigo Cyberpunk Classic",
            years: "1997–2002",
            issueCount: "60 issues",
            creators: "Warren Ellis · Darick Robertson",
            tagline: "Gonzo cyberpunk journalism in a neon-drenched future city.",
            synopsis: "Dragged out of mountain exile back into the sprawling chaos of The City, volatile outlaw journalist Spider Jerusalem wages war on corrupt presidents, corporate cults, and media lies armed only with a laptop and the truth.",
            whyRead: "Blistering satire and dense, endlessly re-readable cyberpunk worldbuilding that feels eerily prescient today.",
            keyCharacters: ["Spider Jerusalem", "Yelena Rossini", "Channon Yarrow", "The Smiler"],
            readingOrder: [
                "Complete Sequential Run: Transmetropolitan #1–60 (Vol. 1 Back on the Street through Vol. 10 One More Time)"
            ],
            relatedIDs: ["planetary", "preacher", "y-the-last-man"],
            wikipediaTitle: "Transmetropolitan",
            coverPalette: (0xD94B1A, 0x121A26)
        ),
        WikiComicEntry(
            id: "planetary",
            title: "Planetary",
            category: .series,
            publisher: "WildStorm / DC",
            era: "WildStorm / DC Complete 27-Issue Saga",
            years: "1999–2009",
            issueCount: "27 issues",
            creators: "Warren Ellis · John Cassaday",
            tagline: "Archaeologists of the impossible uncovering the secret history of the 20th century.",
            synopsis: "Elijah Snow, Jakita Wagner, and The Drummer travel the globe investigating hidden wonders—monster islands, pulp ghosts, and alternate superheroes—while dismantling a shadowy quartet hoarding the world's miracles.",
            whyRead: "A breathtaking love letter to every genre of pop culture, illustrated with cinema-grade precision by John Cassaday.",
            keyCharacters: ["Elijah Snow", "Jakita Wagner", "The Drummer", "Ambrose Chase"],
            readingOrder: [
                "Complete Sequential Run: Planetary #1–27 (plus optional crossover specials: Batman / JLA / The Authority)"
            ],
            relatedIDs: ["transmetropolitan", "hickman-avengers", "watchmen"],
            wikipediaTitle: "Planetary (comics)",
            coverPalette: (0x2A669C, 0x0E1520)
        ),
        WikiComicEntry(
            id: "fables",
            title: "Fables",
            category: .series,
            publisher: "DC / Vertigo",
            era: "2000s Vertigo Flagship Epic (150 Issues)",
            years: "2002–2015",
            issueCount: "150 issues",
            creators: "Bill Willingham · Mark Buckingham",
            tagline: "Fairy-tale exiles living secretly in modern-day New York.",
            synopsis: "Driven from their magical Homelands by a mysterious Adversary, Snow White, Bigby Wolf, Prince Charming, and hundreds of storybook legends run a hidden neighborhood in Manhattan—mixing noir detective plots with epic fantasy.",
            whyRead: "Clever worldbuilding, irresistible character chemistry, and the direct inspiration for The Wolf Among Us.",
            keyCharacters: ["Bigby Wolf", "Snow White", "Boy Blue", "Rose Red", "Flycatcher"],
            readingOrder: [
                "First Major Saga: Vol. 1 Legends in Exile → Vol. 4 March of the Wooden Soldiers → Vol. 11 War and Pieces (#1–75)",
                "Second Half: Vol. 12 The Dark Ages through Vol. 22 Farewell (#76–150)"
            ],
            relatedIDs: ["the-sandman", "monstress", "hellboy"],
            wikipediaTitle: "Fables (comics)",
            coverPalette: (0x2D6E4E, 0x111A16)
        ),
        WikiComicEntry(
            id: "east-of-west",
            title: "East of West",
            category: .series,
            publisher: "Image Comics",
            era: "Creator-Owned Image Sci-Fi Western (45 Issues)",
            years: "2013–2019",
            issueCount: "45 issues",
            creators: "Jonathan Hickman · Nick Dragotta",
            tagline: "A sci-fi Western apocalypse where Death rides for vengeance and love.",
            synopsis: "In an alternate 2064 where the American Civil War fractured the continent into Seven Nations, the Four Horsemen of the Apocalypse gather to end the world—except Death has gone rogue to rescue his stolen son.",
            whyRead: "Sharp graphic design, unforgettable political intrigue, and sleek futuristic gunslinger action.",
            keyCharacters: ["Death", "Babylon", "Xiaolian", "The Ranger", "The Chosen"],
            readingOrder: [
                "Complete Sequential Run: East of West #1–45 (Year One, Year Two & Year Three hardcovers)"
            ],
            relatedIDs: ["hickman-avengers", "secret-wars-2015", "invincible"],
            wikipediaTitle: "East of West",
            coverPalette: (0xB83227, 0x1C1712)
        ),
        WikiComicEntry(
            id: "monstress",
            title: "Monstress",
            category: .series,
            publisher: "Image Comics",
            era: "Creator-Owned Image Dark Fantasy (2015–present)",
            years: "2015–present",
            issueCount: "Ongoing (50+ issues)",
            creators: "Marjorie Liu · Sana Takeda",
            tagline: "Lush art-deco dark fantasy in a matriarchal world torn by war.",
            synopsis: "In a war-ravaged steampunk Asia inspired by early 20th-century art deco, teenage Arcanic survivor Maika Halfwolf searches for the truth about her late mother while sharing her body with an ancient eldritch monster.",
            whyRead: "Multi-Hugo and Eisner winner featuring some of the most jaw-droppingly ornate painted comic art ever published.",
            keyCharacters: ["Maika Halfwolf", "Zinn", "Kippa", "Master Ren"],
            readingOrder: [
                "Complete Sequential Run: Monstress Vol. 1 Awakening (#1–6) through Vol. 9+ (ongoing)"
            ],
            relatedIDs: ["saga", "fables", "something-is-killing"],
            wikipediaTitle: "Monstress (comics)",
            coverPalette: (0x8F6B28, 0x1B1410)
        ),
        WikiComicEntry(
            id: "something-is-killing",
            title: "Something Is Killing the Children",
            category: .series,
            publisher: "BOOM! Studios",
            era: "BOOM! Studios Modern Horror (2019–present)",
            years: "2019–present",
            issueCount: "Ongoing (40+ issues)",
            creators: "James Tynion IV · Werther Dell'Edera",
            tagline: "Only children can see the monsters—and only Erica Slaughter hunts them.",
            synopsis: "When children begin vanishing in a quiet Wisconsin town, a mysterious masked hunter named Erica Slaughter arrives from the secret Order of St. George to slay the terrifying creatures born from human fear.",
            whyRead: "Taut, atmospheric modern horror with iconic visual design and relentless page-turning suspense.",
            keyCharacters: ["Erica Slaughter", "Aaron Slaughter", "Tommy", "Octo"],
            readingOrder: [
                "Archer's Peak Saga: Something Is Killing the Children #1–15 (Vol. 1–3)",
                "Origin & Expansion: #16–20 (Erica's origin) → #21–ongoing & spin-off House of Slaughter"
            ],
            relatedIDs: ["hellboy", "immortal-hulk", "locke-and-key"],
            wikipediaTitle: "Something Is Killing the Children",
            coverPalette: (0xA81822, 0x101014)
        ),

        // ============================================================
        // ADDITIONAL STANDALONE BOOKS & GRAPHIC NOVELS (+16 -> 34 total)
        // ============================================================
        WikiComicEntry(
            id: "batman-killing-joke",
            title: "Batman: The Killing Joke",
            category: .standalone,
            publisher: "DC Comics",
            era: "Post-Crisis Batman Classic (1988)",
            years: "1988",
            issueCount: "1 prestige one-shot",
            creators: "Alan Moore · Brian Bolland",
            tagline: "All it takes is one bad day to reduce the sanest man alive to lunacy.",
            synopsis: "Intercutting a tragic possible origin for the Joker with his brutal assault on Barbara and Commissioner Gordon, the Clown Prince of Crime tries to prove that anyone—even Gotham's best man—can snap.",
            whyRead: "Razor-sharp psychological horror with Brian Bolland's immaculate inks and one of the most debated final pages in comics.",
            keyCharacters: ["Batman", "The Joker", "James Gordon", "Barbara Gordon"],
            readingOrder: [
                "Era Context: Post-Crisis Batman era (takes place before Barbara Gordon becomes Oracle)",
                "Core Story: Batman: The Killing Joke (complete one-shot)",
                "Aftermath: Barbara Gordon becomes Oracle in Suicide Squad / Birds of Prey & Batman: No Man's Land"
            ],
            relatedIDs: ["batman-year-one", "batman-arkham-asylum", "dark-knight-returns"],
            wikipediaTitle: "Batman: The Killing Joke",
            coverPalette: (0x6B2D8F, 0x160C1E)
        ),
        WikiComicEntry(
            id: "batman-arkham-asylum",
            title: "Arkham Asylum: A Serious House on Serious Earth",
            category: .standalone,
            publisher: "DC Comics",
            era: "Standalone Gothic Batman Graphic Novel",
            years: "1989",
            issueCount: "1 graphic novel",
            creators: "Grant Morrison · Dave McKean",
            tagline: "The inmates have taken over the asylum—and they want Batman inside.",
            synopsis: "On April Fool's Day, the Joker seizes Arkham Asylum and demands Batman enter alone, plunging the Dark Knight through a surreal, nightmare corridor of his own rogues gallery and Amadeus Arkham's haunted history.",
            whyRead: "Dave McKean's mixed-media painted nightmare visuals make this unlike any other superhero graphic novel ever published.",
            keyCharacters: ["Batman", "The Joker", "Amadeus Arkham", "Two-Face", "Killer Croc"],
            readingOrder: [
                "Complete Standalone: Arkham Asylum — A Serious House on Serious Earth (self-contained graphic novel)"
            ],
            relatedIDs: ["batman-killing-joke", "batman-long-halloween", "the-sandman"],
            wikipediaTitle: "Arkham Asylum: A Serious House on Serious Earth",
            coverPalette: (0x3F2F38, 0x0C0A0E)
        ),
        WikiComicEntry(
            id: "superman-for-all-seasons",
            title: "Superman for All Seasons",
            category: .standalone,
            publisher: "DC Comics",
            era: "Modern-Age Superman Origin Retelling",
            years: "1998",
            issueCount: "4 prestige issues",
            creators: "Jeph Loeb · Tim Sale",
            tagline: "Four seasons in the life of a Smallville boy learning to carry the sky.",
            synopsis: "Told through four narrators across Spring, Summer, Autumn, and Winter—Jonathan Kent, Lois Lane, Lex Luthor, and Lana Lang—this intimate tale follows Clark Kent's leap from Kansas farmland to Metropolis.",
            whyRead: "Warm Norman Rockwell-inspired watercolors and heartfelt storytelling that celebrates Clark's humanity above his powers.",
            keyCharacters: ["Clark Kent / Superman", "Jonathan Kent", "Lois Lane", "Lex Luthor", "Lana Lang"],
            readingOrder: [
                "Complete Standalone: Superman for All Seasons #1–4 (early-years origin companion to Batman: Year One)"
            ],
            relatedIDs: ["all-star-superman", "spider-man-blue", "supergirl-woman-of-tomorrow"],
            wikipediaTitle: "Superman for All Seasons",
            coverPalette: (0xD18A26, 0x1C3454)
        ),
        WikiComicEntry(
            id: "spider-man-kravens-last-hunt",
            title: "Spider-Man: Kraven's Last Hunt",
            category: .standalone,
            publisher: "Marvel Comics",
            era: "1980s Black-Suit Spider-Man Era",
            years: "1987",
            issueCount: "6 issues",
            creators: "J.M. DeMatteis · Mike Zeck",
            tagline: "Kraven buried Spider-Man alive—to prove he could be the Spider better.",
            synopsis: "Haunted by years of defeat, Sergei Kravinoff shoots, buries, and impersonates Spider-Man across a rain-soaked New York—forcing Peter Parker to claw his way out of his own grave for Mary Jane.",
            whyRead: "Gothic, operatic, and fiercely intense—widely considered the greatest Spider-Man storyline of all time.",
            keyCharacters: ["Spider-Man", "Kraven the Hunter", "Mary Jane Watson", "Vermin"],
            readingOrder: [
                "Era Context: Shortly after Peter Parker & Mary Jane's wedding (wearing his cloth black costume)",
                "Core Story: Web of Spider-Man #31–32 → Amazing Spider-Man #293–294 → Spectacular Spider-Man #131–132",
                "Optional Follow-Up: Soul of the Hunter one-shot"
            ],
            relatedIDs: ["spider-man-blue", "ultimate-spider-man", "daredevil-born-again"],
            wikipediaTitle: "Kraven's Last Hunt",
            coverPalette: (0x6B2A1E, 0x120E14)
        ),
        WikiComicEntry(
            id: "old-man-logan",
            title: "Wolverine: Old Man Logan",
            category: .standalone,
            publisher: "Marvel Comics",
            era: "Alternate Future Wastelands (Earth-807128)",
            years: "2008–2009",
            issueCount: "8 issues",
            creators: "Mark Millar · Steve McNiven",
            tagline: "Fifty years after the villains won, Logan swore he'd never pop his claws again.",
            synopsis: "In a post-apocalyptic America carved up by Red Skull, Doom, and the Hulk Gang, a pacifist aging Logan takes a cross-country delivery job with a blind Hawkeye to save his family's farm.",
            whyRead: "High-octane superhero Western road movie with iconic McNiven art that inspired the acclaimed film Logan.",
            keyCharacters: ["Wolverine (Logan)", "Hawkeye", "Red Skull", "Hulk", "Emma Frost"],
            readingOrder: [
                "Complete Standalone: Wolverine (2003) #66–72 + Giant-Size Old Man Logan #1",
                "Later Tie-In: Secret Wars: Old Man Logan (2015) brings this Logan into main Earth-616"
            ],
            relatedIDs: ["civil-war", "x-men-days-of-future-past", "east-of-west"],
            wikipediaTitle: "Old Man Logan",
            coverPalette: (0xB35A1E, 0x1C120B)
        ),
        WikiComicEntry(
            id: "x-men-days-of-future-past",
            title: "X-Men: Days of Future Past",
            category: .standalone,
            publisher: "Marvel Comics",
            era: "Claremont & Byrne Uncanny X-Men Era",
            years: "1981",
            issueCount: "2 issues",
            creators: "Chris Claremont · John Byrne",
            tagline: "An adult Kitty Pryde sends her mind back in time to stop an assassination.",
            synopsis: "In a grim future where giant Sentinels have exterminated most mutants and heroes, Kate Pryde projects her consciousness into her teenage self in 1980 to prevent Mystique's Brotherhood from triggering the apocalypse.",
            whyRead: "Two lean, breathless issues that invented the superhero dystopian time-travel template.",
            keyCharacters: ["Kitty Pryde", "Wolverine", "Storm", "Mystique", "Senator Kelly"],
            readingOrder: [
                "Before: Uncanny X-Men #129–137 (Dark Phoenix Saga) & #139–140 (Kitty Pryde joins)",
                "Core Story: Uncanny X-Men #141–142 (complete 2-issue classic)",
                "Legacy: Inspires Bishop's arrival, Age of Apocalypse, and Future-timeline X-Men arcs"
            ],
            relatedIDs: ["uncanny-x-men", "x-men-dark-phoenix", "age-of-apocalypse"],
            wikipediaTitle: "Days of Future Past",
            coverPalette: (0x325E96, 0x141222)
        ),
        WikiComicEntry(
            id: "x-men-dark-phoenix",
            title: "X-Men: The Dark Phoenix Saga",
            category: .standalone,
            publisher: "Marvel Comics",
            era: "Claremont & Byrne Uncanny X-Men Era",
            years: "1980",
            issueCount: "9 issues",
            creators: "Chris Claremont · John Byrne",
            tagline: "Absolute cosmic power corrupts the X-Men's brightest heart.",
            synopsis: "Manipulated by Mastermind and the Hellfire Club, Jean Grey's cosmic Phoenix persona breaks free and devours a star—putting the X-Men on trial against the Shi'ar Imperial Guard on the Blue Area of the Moon.",
            whyRead: "Mythic superhero tragedy that shattered the status quo and proved mainstream comics could deliver devastating emotional stakes.",
            keyCharacters: ["Jean Grey / Dark Phoenix", "Cyclops", "Wolverine", "Emma Frost", "Storm"],
            readingOrder: [
                "Optional Lead-In: Uncanny X-Men #101–108 (The Phoenix Saga)",
                "Core Story: Uncanny X-Men #129–137 (collected as The Dark Phoenix Saga)",
                "Immediate Next Arc: Uncanny X-Men #141–142 (Days of Future Past)"
            ],
            relatedIDs: ["uncanny-x-men", "x-men-days-of-future-past", "house-of-m"],
            wikipediaTitle: "The Dark Phoenix Saga",
            coverPalette: (0xC94116, 0x1E0B0E)
        ),
        WikiComicEntry(
            id: "batman-hush",
            title: "Batman: Hush",
            category: .standalone,
            publisher: "DC Comics",
            era: "Early 2000s Post-No Man's Land Batman Era",
            years: "2002–2003",
            issueCount: "12 issues",
            creators: "Jeph Loeb · Jim Lee",
            tagline: "A bandaged mastermind pulls every string in Batman's rogues gallery.",
            synopsis: "Someone who knows Bruce Wayne's deepest secrets is orchestrating Poison Ivy, Killer Croc, Joker, Riddler, and even Superman against him—forcing Batman to trust Catwoman and childhood friend Thomas Elliot.",
            whyRead: "Jim Lee's career-defining blockbuster pencils turn this mystery tour of Gotham into pure widescreen comic candy.",
            keyCharacters: ["Batman", "Catwoman", "Hush", "Nightwing", "The Riddler"],
            readingOrder: [
                "Era Context: Set after Batman: No Man's Land (Oracle, Nightwing, and Huntress established)",
                "Core Story: Batman #608–619 (complete 12-issue mystery)",
                "Direct Follow-Ups: Batman: Under the Red Hood & Heart of Hush (Paul Dini)"
            ],
            relatedIDs: ["batman-long-halloween", "batman-snyder-capullo", "batman-year-one"],
            wikipediaTitle: "Batman: Hush",
            coverPalette: (0x2A3F66, 0x0E121A)
        ),
        WikiComicEntry(
            id: "supergirl-woman-of-tomorrow",
            title: "Supergirl: Woman of Tomorrow",
            category: .standalone,
            publisher: "DC Comics",
            era: "DC Infinite Frontier · Standalone Cosmic Mini",
            years: "2021–2022",
            issueCount: "8 issues",
            creators: "Tom King · Bilquis Evely",
            tagline: "True Grit in deep space with Kara Zor-El.",
            synopsis: "Trying to quietly celebrate her 21st birthday under a red sun, Supergirl is hired by a fierce alien girl named Ruthye to hunt down the brigand who murdered her father across strange, vivid galaxies.",
            whyRead: "Bilquis Evely's luminous fantasy artwork and Kara's hard-won grace make this one of DC's finest modern mini-series.",
            keyCharacters: ["Supergirl (Kara Zor-El)", "Ruthye Marye Knoll", "Krypto", "Krem of the Yellow Hills"],
            readingOrder: [
                "Complete Standalone: Supergirl: Woman of Tomorrow #1–8 (zero prior Supergirl reading required)"
            ],
            relatedIDs: ["all-star-superman", "mister-miracle", "the-vision"],
            wikipediaTitle: "Supergirl: Woman of Tomorrow",
            coverPalette: (0xC75B39, 0x161E3B)
        ),
        WikiComicEntry(
            id: "doctor-strange-triumph-torment",
            title: "Doctor Strange & Doctor Doom: Triumph and Torment",
            category: .standalone,
            publisher: "Marvel Comics",
            era: "Classic 1980s Marvel Graphic Novel",
            years: "1989",
            issueCount: "1 graphic novel",
            creators: "Roger Stern · Mike Mignola",
            tagline: "Marvel's Sorcerer Supreme and Latveria's monarch descend into Hell together.",
            synopsis: "After winning a mystical trial that obligates Doctor Strange to grant him one boon, Doctor Doom demands Strange's help to descend into Mephisto's realm and free his mother Cynthia's damned soul.",
            whyRead: "Early Mike Mignola magic paired with the definitive character study of Victor von Doom's pride and tragedy.",
            keyCharacters: ["Doctor Doom", "Doctor Strange", "Mephisto", "Cynthia von Doom"],
            readingOrder: [
                "Complete Standalone: Marvel Graphic Novel #49 — Doctor Strange & Doctor Doom: Triumph and Torment",
                "Recommended Pairings: Fantastic Four (Hickman) & Secret Wars (2015) for Doom's full arc"
            ],
            relatedIDs: ["secret-wars-2015", "hellboy", "fantastic-four-hickman"],
            wikipediaTitle: "Doctor Strange and Doctor Doom: Triumph and Torment",
            coverPalette: (0x246B43, 0x140D1A)
        ),
        WikiComicEntry(
            id: "wonder-woman-dead-earth",
            title: "Wonder Woman: Dead Earth",
            category: .standalone,
            publisher: "DC Black Label",
            era: "DC Black Label · Out-of-Continuity Future",
            years: "2019–2020",
            issueCount: "4 prestige issues",
            creators: "Daniel Warren Johnson",
            tagline: "Diana wakes up centuries after humanity burned the world to ash.",
            synopsis: "Emerging from suspended animation into a nuclear wasteland overrun by mutated monsters, Wonder Woman vows to protect the last remnants of humankind—while uncovering the devastating truth of what caused the apocalypse.",
            whyRead: "Raw, kinetic brushwork and emotional fury from Daniel Warren Johnson that reimagines Diana as a mythic warrior.",
            keyCharacters: ["Wonder Woman", "Dee", "Cheetah", "Batman", "Superman"],
            readingOrder: [
                "Complete Standalone: Wonder Woman: Dead Earth #1–4 (self-contained post-apocalyptic epic)"
            ],
            relatedIDs: ["do-a-powerbomb", "kingdom-come", "old-man-logan"],
            wikipediaTitle: "Wonder Woman: Dead Earth",
            coverPalette: (0x9C2D24, 0x1A130F)
        ),
        WikiComicEntry(
            id: "from-hell",
            title: "From Hell",
            category: .standalone,
            publisher: "Top Shelf / Knockabout",
            era: "Standalone Historical Graphic Novel",
            years: "1989–1998",
            issueCount: "10 issues + appendix",
            creators: "Alan Moore · Eddie Campbell",
            tagline: "The dark architecture of Victorian London and the birth of the 20th century.",
            synopsis: "Expanding the Jack the Ripper mystery into a sprawling historical autopsy of 1888 Whitechapel, royal conspiracy, occult London geography, and the women caught in the machinery of empire.",
            whyRead: "Scratchy, atmospheric pen-and-ink mastery and staggering historical research—one of the towering achievements of adult comics.",
            keyCharacters: ["Inspector Frederick Abberline", "Sir William Gull", "Mary Kelly", "John Netley"],
            readingOrder: [
                "Complete Standalone: From Hell #1–10 + Dance of the Gull Catchers appendix (complete volume)"
            ],
            relatedIDs: ["watchmen", "v-for-vendetta", "maus"],
            wikipediaTitle: "From Hell",
            coverPalette: (0x4D3D32, 0x121010)
        ),
        WikiComicEntry(
            id: "scott-pilgrim",
            title: "Scott Pilgrim",
            category: .standalone,
            publisher: "Oni Press",
            era: "Standalone 6-Volume Indie Graphic Novel",
            years: "2004–2010",
            issueCount: "6 graphic novels",
            creators: "Bryan Lee O'Malley",
            tagline: "To date Ramona Flowers, slacker bassist Scott must defeat her seven evil exes.",
            synopsis: "Blending Toronto indie-rock slacker comedy with arcade fighting-game logic, 23-year-old Scott Pilgrim learns to grow up while battling vegan psychics, ninjas, and his own messy romantic history.",
            whyRead: "Infectious pacing, sharp humor, and manga-inspired visual energy that defined a whole generation of indie comics.",
            keyCharacters: ["Scott Pilgrim", "Ramona Flowers", "Knives Chau", "Wallace Wells", "Gideon Graves"],
            readingOrder: [
                "Vol. 1: Precious Little Life → Vol. 2: vs. the World → Vol. 3: & the Infinite Sadness",
                "Vol. 4: Gets It Together → Vol. 5: vs. the Universe → Vol. 6: Finest Hour"
            ],
            relatedIDs: ["bone", "paper-girls", "invincible"],
            wikipediaTitle: "Scott Pilgrim",
            coverPalette: (0xD9386A, 0x1A1633)
        ),
        WikiComicEntry(
            id: "bone",
            title: "Bone",
            category: .standalone,
            publisher: "Cartoon Books",
            era: "Complete 9-Volume Fantasy Epic",
            years: "1991–2004",
            issueCount: "55 issues (9 volumes)",
            creators: "Jeff Smith",
            tagline: "Walt Kelly's Pogo stumbles straight into The Lord of the Rings.",
            synopsis: "Run out of Boneville, the three cartoon Bone cousins—earnest Fone Bone, scheming Phoney, and goofy Smiley—get lost in a mysterious valley where dragons, rat creatures, and an ancient shadow war await.",
            whyRead: "Effortlessly evolves from laugh-out-loud cartoon slapstick into a sweeping all-ages fantasy epic.",
            keyCharacters: ["Fone Bone", "Phoney Bone", "Smiley Bone", "Thorn", "Gran'ma Ben"],
            readingOrder: [
                "Books 1–3: Out from Boneville → The Great Cow Race → Eyes of the Storm",
                "Books 4–6: The Dragonslayer → Rock Jaw → Old Man's Cave",
                "Books 7–9: Ghost Circles → Treasure Hunters → Crown of Horns (One-Volume Edition)"
            ],
            relatedIDs: ["scott-pilgrim", "fables", "saga"],
            wikipediaTitle: "Bone (comics)",
            coverPalette: (0x2B7A54, 0x121C16)
        ),
        WikiComicEntry(
            id: "do-a-powerbomb",
            title: "Do a Powerbomb!",
            category: .standalone,
            publisher: "Image Comics",
            era: "Standalone Image Miniseries",
            years: "2022",
            issueCount: "7 issues",
            creators: "Daniel Warren Johnson",
            tagline: "A cosmic pro-wrestling tournament where the prize is bringing back the dead.",
            synopsis: "Lona Steelrose wants nothing more than to follow in her late wrestling-legend mother's footsteps. When a necromancer invites her to an intergalactic tag-team tournament to resurrect her mom, every suplex hits with heart.",
            whyRead: "Explosive, joyous, tear-jerking action—Eisner winner that makes you cheer even if you've never watched wrestling.",
            keyCharacters: ["Lona Steelrose", "Cobrasun", "Willard Necroton", "Yua Steelrose"],
            readingOrder: [
                "Complete Standalone: Do a Powerbomb! #1–7 (complete single-volume trade)"
            ],
            relatedIDs: ["wonder-woman-dead-earth", "invincible", "the-many-deaths-of-laila-starr"],
            wikipediaTitle: "Do a Powerbomb",
            coverPalette: (0xD43F6E, 0x1A1124)
        ),
        WikiComicEntry(
            id: "the-many-deaths-of-laila-starr",
            title: "The Many Deaths of Laila Starr",
            category: .standalone,
            publisher: "BOOM! Studios",
            era: "Standalone BOOM! Literary Miniseries",
            years: "2021",
            issueCount: "5 issues",
            creators: "Ram V · Filipe Andrade",
            tagline: "Fired from her job, the avatar of Death gets one mortal body in Mumbai.",
            synopsis: "With humanity on the verge of discovering immortality in Mumbai, Death is laid off and cast into the body of a twenty-something woman named Laila Starr—setting off to meet the boy destined to end her career.",
            whyRead: "Gorgeously colored, poetic, and quietly devastating—a modern companion piece to Daytripper.",
            keyCharacters: ["Laila Starr (Death)", "Darius Shah", "Pranay"],
            readingOrder: [
                "Complete Standalone: The Many Deaths of Laila Starr #1–5 (complete single-volume trade)"
            ],
            relatedIDs: ["daytripper", "the-sandman", "do-a-powerbomb"],
            wikipediaTitle: "The Many Deaths of Laila Starr",
            coverPalette: (0xD96528, 0x261224)
        ),

        // ============================================================
        // ADDITIONAL EVENT BOOKS & CROSSOVERS (+16 -> 32 total)
        // ============================================================
        WikiComicEntry(
            id: "house-of-x-powers-of-x",
            title: "House of X / Powers of X",
            category: .event,
            publisher: "Marvel Comics",
            era: "Krakoa Era Launch (2019–2024)",
            years: "2019",
            issueCount: "12 issues",
            creators: "Jonathan Hickman · Pepe Larraz · R.B. Silva",
            tagline: "While you slept, the world changed.",
            synopsis: "Across two interlocking miniseries spanning the present, 100 years ahead, and 1,000 years in the future, Charles Xavier and Magneto unite every mutant on Earth to found the sovereign living island nation of Krakoa.",
            whyRead: "The boldest X-Men reinvention in forty years—mind-bending sci-fi worldbuilding paired with jaw-dropping Pepe Larraz art.",
            keyCharacters: ["Moira MacTaggert", "Professor X", "Magneto", "Cyclops", "Mystique"],
            readingOrder: [
                "Entry Point: Clean relaunch of the X-Men line (no prior issues required)",
                "Main Event: House of X #1–6 & Powers of X #1–6 in official interleaved order",
                "Krakoa Era Next: Dawn of X → X of Swords → Hellfire Gala → Inferno (2021) → A.X.E.: Judgment Day → Fall of X"
            ],
            relatedIDs: ["secret-wars-2015", "hickman-avengers", "uncanny-x-men"],
            wikipediaTitle: "House of X and Powers of X",
            coverPalette: (0x248A5E, 0x101824)
        ),
        WikiComicEntry(
            id: "secret-invasion",
            title: "Secret Invasion",
            category: .event,
            publisher: "Marvel Comics",
            era: "Bendis Avengers Era · Bridge from Civil War to Dark Reign",
            years: "2008",
            issueCount: "8 issues",
            creators: "Brian Michael Bendis · Leinil Francis Yu",
            tagline: "Who do you trust?",
            synopsis: "Discovering that shapeshifting Skrulls have secretly infiltrated Earth's superhero teams and intelligence agencies for years, the fractured post-Civil War Avengers must fight an invasion when anyone beside them could be an imposter.",
            whyRead: "Paranoid spy-thriller tension that directly sets up Norman Osborn's Dark Reign and Siege.",
            keyCharacters: ["Nick Fury", "Iron Man", "Spider-Woman", "Luke Cage", "Queen Veranke"],
            readingOrder: [
                "Era Lead-In: Civil War (2006) → New Avengers: Illuminati #1–5 → New Avengers #31–39 & Mighty Avengers #7–11",
                "Main Event: Secret Invasion #1–8",
                "Immediate Fallout: Norman Osborn replaces S.H.I.E.L.D. with H.A.M.M.E.R., launching the Dark Reign era → Siege (2010)"
            ],
            relatedIDs: ["civil-war", "siege", "house-of-m"],
            wikipediaTitle: "Secret Invasion",
            coverPalette: (0x2E7D32, 0x0F1710)
        ),
        WikiComicEntry(
            id: "infinity-2013",
            title: "Infinity",
            category: .event,
            publisher: "Marvel Comics",
            era: "Hickman Avengers / Multiverse Saga (Act 2)",
            years: "2013",
            issueCount: "6 issues + Avengers tie-ins",
            creators: "Jonathan Hickman · Jim Cheung · Jerome Opeña · Dustin Weaver",
            tagline: "While the Avengers fight in deep space, Thanos invades Earth.",
            synopsis: "As Captain America leads the Avengers alongside the Kree, Shi'ar, and Skrulls against the ancient Builders, Thanos and his ruthless Black Order descend on an undefended Earth hunting his hidden son.",
            whyRead: "Introduces the Black Order (Cull Obsidian, Ebony Maw, Corvus Glaive) and serves as the explosive midpoint of Hickman's Avengers saga.",
            keyCharacters: ["Thanos", "Black Bolt", "Captain America", "Thor", "Corvus Glaive"],
            readingOrder: [
                "Direct Lead-In: Avengers (2012) #1–17 & New Avengers (2013) #1–8",
                "Main Event: Infinity #1–6 interleaved with Avengers #18–23 & New Avengers #9–12",
                "Direct Follow-Up: Inhumanity → Avengers/New Avengers: Time Runs Out → Secret Wars (2015)"
            ],
            relatedIDs: ["hickman-avengers", "secret-wars-2015", "infinity-gauntlet"],
            wikipediaTitle: "Infinity (comic book)",
            coverPalette: (0x5A2E8F, 0x101020)
        ),
        WikiComicEntry(
            id: "annihilation-conquest",
            title: "Annihilation: Conquest",
            category: .event,
            publisher: "Marvel Comics",
            era: "Abnett & Lanning Marvel Cosmic Saga (Act 2)",
            years: "2007–2008",
            issueCount: "6 issues + tie-ins",
            creators: "Dan Abnett · Andy Lanning · Tom Raney",
            tagline: "The techno-organic Phalanx seals off Kree space under a familiar conqueror.",
            synopsis: "Still reeling from the Annihilation Wave, the Kree Empire is assimilated overnight by the Phalanx led by Ultron—forcing Star-Lord to assemble a ragtag dirty-dozen strike team that becomes the Guardians of the Galaxy.",
            whyRead: "Directly forms the modern Guardians of the Galaxy (Star-Lord, Rocket, Groot, Mantis) in a gripping space-war sequel.",
            keyCharacters: ["Star-Lord", "Rocket Raccoon", "Groot", "Nova", "Ultron"],
            readingOrder: [
                "Direct Prerequisite: Annihilation (2006) → Annihilation: Conquest Prologue #1",
                "Core Minis: Star-Lord, Quasar, Wraith (#1–4 each) & Nova (2007) #4–10",
                "Main Event: Annihilation: Conquest #1–6",
                "Direct Follow-Up: Launches Guardians of the Galaxy (2008) → War of Kings (2009)"
            ],
            relatedIDs: ["annihilation", "war-of-kings", "infinity-gauntlet"],
            wikipediaTitle: "Annihilation: Conquest",
            coverPalette: (0x1B6B78, 0x0C1420)
        ),
        WikiComicEntry(
            id: "war-of-kings",
            title: "War of Kings",
            category: .event,
            publisher: "Marvel Comics",
            era: "Abnett & Lanning Marvel Cosmic Saga (Act 3)",
            years: "2009",
            issueCount: "6 issues",
            creators: "Dan Abnett · Andy Lanning · Paul Pelletier",
            tagline: "Black Bolt's Inhumans collide with Emperor Vulcan's Shi'ar armada.",
            synopsis: "When the ruthless mutant Vulcan seizes the Shi'ar throne and launches a brutal expansion, Black Bolt leads the Inhumans and Kree Empire into an interstellar clash that threatens to tear open reality itself.",
            whyRead: "High-stakes Game of Thrones in space, bridging Annihilation: Conquest directly into Realm of Kings and Thanos Imperative.",
            keyCharacters: ["Black Bolt", "Vulcan", "Medusa", "Gladiator", "Star-Lord"],
            readingOrder: [
                "Era Build-Up: Annihilation → Annihilation: Conquest → X-Men: Rise and Fall of the Shi'ar Empire → Secret Invasion: Inhumans",
                "Main Event: War of Kings #1–6 (with Guardians of the Galaxy #13–17 & Nova #23–28)",
                "Direct Finale: Realm of Kings (2010) → The Thanos Imperative #1–6 (2010)"
            ],
            relatedIDs: ["annihilation", "annihilation-conquest", "infinity-2013"],
            wikipediaTitle: "War of Kings",
            coverPalette: (0x9C244E, 0x140E24)
        ),
        WikiComicEntry(
            id: "fear-itself",
            title: "Fear Itself",
            category: .event,
            publisher: "Marvel Comics",
            era: "The Heroic Age (Post-Siege Era)",
            years: "2011",
            issueCount: "7 issues",
            creators: "Matt Fraction · Stuart Immonen",
            tagline: "Seven ancient Asgardian hammers fall to Earth—and awaken the God of Fear.",
            synopsis: "When Sin frees Odin's forgotten brother Cul, the Serpent, cursed hammers transform Marvel icons like Juggernaut, Hulk, and the Thing into unstoppable avatars of terror—forcing Tony Stark to forge Asgardian armor.",
            whyRead: "Stuart Immonen's razor-sharp action staging turns Norse apocalypse mythology into a vivid popcorn event.",
            keyCharacters: ["Thor", "Iron Man", "Captain America", "Odin", "The Serpent"],
            readingOrder: [
                "Era Context: Set during the Heroic Age after Siege (2010) with Asgard rebuilt in Oklahoma",
                "Direct Prelude: Fear Itself: Book of the Skull #1",
                "Main Event: Fear Itself #1–7 (key tie-ins: Invincible Iron Man #503–509, Journey into Mystery #622–630)",
                "Aftermath: Leads into Shattered Heroes & Avengers vs. X-Men (2012)"
            ],
            relatedIDs: ["siege", "war-of-the-realms", "thor-god-of-thunder"],
            wikipediaTitle: "Fear Itself (comics)",
            coverPalette: (0x344B78, 0x101420)
        ),
        WikiComicEntry(
            id: "war-of-the-realms",
            title: "War of the Realms",
            category: .event,
            publisher: "Marvel Comics",
            era: "Jason Aaron Thor Saga Finale (Fresh Start Era)",
            years: "2019",
            issueCount: "6 issues",
            creators: "Jason Aaron · Russell Dauterman",
            tagline: "Nine realms have fallen. Midgard is last.",
            synopsis: "After conquering nine of the Ten Realms, Dark Elf tyrant Malekith unleashes Frost Giants, Fire Goblins, and Dark Elves upon Manhattan—uniting Thor, Jane Foster, Daredevil, and all of Marvel's heroes in a fantasy war.",
            whyRead: "Russell Dauterman's lush fantasy page layouts bring Jason Aaron's seven-year Thor saga to a thrilling crescendo.",
            keyCharacters: ["Thor", "Jane Foster", "Malekith", "Loki", "Daredevil"],
            readingOrder: [
                "Era Build-Up: Thor: God of Thunder #1–25 → Original Sin → Thor (2014) & The Mighty Thor (Jane Foster) → Thor (2018) #1–11",
                "Main Event: War of the Realms #1–6 (with Thor #12–14)",
                "Epilogue: War of the Realms Omega #1 → King Thor #1–4 & Valkyrie: Jane Foster"
            ],
            relatedIDs: ["thor-god-of-thunder", "fear-itself", "siege"],
            wikipediaTitle: "The War of the Realms",
            coverPalette: (0xB8321A, 0x161224)
        ),
        WikiComicEntry(
            id: "avengers-vs-x-men",
            title: "Avengers vs. X-Men",
            category: .event,
            publisher: "Marvel Comics",
            era: "Post-House of M Decimation Era Climax",
            years: "2012",
            issueCount: "12 issues",
            creators: "Brian Michael Bendis · Jonathan Hickman · Jason Aaron · John Romita Jr.",
            tagline: "The Phoenix Force returns to Earth—and two flagship teams go to war.",
            synopsis: "When the cosmic Phoenix heads straight for mutant messiah Hope Summers, Captain America views it as an extinction threat while Cyclops sees mutantkind's rebirth—igniting a global showdown that splits the Phoenix among five X-Men.",
            whyRead: "Wall-to-wall dream matchups and huge consequences that reshaped Cyclops and the mutant status quo.",
            keyCharacters: ["Cyclops", "Captain America", "Hope Summers", "Wolverine", "Scarlet Witch"],
            readingOrder: [
                "Era Build-Up: House of M (2005) → Messiah Complex → Second Coming → X-Men: Schism (2011) → Avengers: X-Sanction",
                "Main Event: Avengers vs. X-Men #0–12 (optional fights: AvX: Versus #1–6)",
                "Aftermath: AvX: Consequences #1–5 → launches Marvel NOW! (All-New X-Men, Uncanny Avengers, Hickman's Avengers)"
            ],
            relatedIDs: ["house-of-m", "x-men-dark-phoenix", "civil-war"],
            wikipediaTitle: "Avengers vs. X-Men",
            coverPalette: (0xC43B1B, 0x17243D)
        ),
        WikiComicEntry(
            id: "judgment-day",
            title: "A.X.E.: Judgment Day",
            category: .event,
            publisher: "Marvel Comics",
            era: "Krakoa Era · Destiny of X",
            years: "2022",
            issueCount: "6 issues + Alpha/Omega",
            creators: "Kieron Gillen · Valerio Schiti",
            tagline: "A newly awakened Celestial gives humanity 24 hours to prove it deserves to live.",
            synopsis: "When the Eternals declare war on Krakoa's mutants, Iron Man and Mister Sinister accidentally awaken a dormant Celestial who decides to pass personal moral judgment on every single person—hero and civilian—on Earth.",
            whyRead: "Smart, character-driven event storytelling where the real climax isn't punching a god, but surviving self-examination.",
            keyCharacters: ["Iron Man", "Captain America", "Druig", "Jean Grey", "The Progenitor"],
            readingOrder: [
                "Era Build-Up: House of X / Powers of X → Eternals (Kieron Gillen) #1–12 → Immortal X-Men #1–4",
                "Direct Prelude: A.X.E.: Eve of Judgment #1",
                "Main Event: A.X.E.: Judgment Day #1–6 (key tie-ins: Immortal X-Men #5–7, X-Men Red #5–7)",
                "Aftermath: A.X.E.: Judgment Day Omega #1 → Sins of Sinister → Fall of X"
            ],
            relatedIDs: ["house-of-x-powers-of-x", "the-wicked-and-the-divine", "avengers-vs-x-men"],
            wikipediaTitle: "A.X.E.: Judgment Day",
            coverPalette: (0xA8243E, 0x161426)
        ),
        WikiComicEntry(
            id: "sinestro-corps-war",
            title: "Green Lantern: The Sinestro Corps War",
            category: .event,
            publisher: "DC Comics",
            era: "Geoff Johns Green Lantern Saga (Post-Infinite Crisis)",
            years: "2007",
            issueCount: "11-part crossover",
            creators: "Geoff Johns · Dave Gibbons · Ivan Reis · Ethan Van Sciver",
            tagline: "In blackest day, in brightest night, beware your fears made into light.",
            synopsis: "Arming the universe's most terrifying villains—including Superboy-Prime, Cyborg Superman, and the Anti-Monitor—with yellow rings of fear, Sinestro launches an all-out galactic siege on Oa and Earth.",
            whyRead: "Nonstop Star Wars-meets-superheroes spectacle widely ranked among DC's very best modern crossover events.",
            keyCharacters: ["Hal Jordan", "Sinestro", "Kyle Rayner", "John Stewart", "Anti-Monitor"],
            readingOrder: [
                "Direct Build-Up: Green Lantern: Rebirth (2004) → Infinite Crisis (2005) → Green Lantern: Sinestro Corps Special #1",
                "Main Event: Green Lantern #21–25 interleaved with Green Lantern Corps #14–19",
                "Direct Sequel: Introduces the War of Light leading directly into Blackest Night (2009)"
            ],
            relatedIDs: ["blackest-night", "green-lantern-johns", "infinite-crisis"],
            wikipediaTitle: "Sinestro Corps War",
            coverPalette: (0xD4A617, 0x0E1F16)
        ),
        WikiComicEntry(
            id: "identity-crisis",
            title: "Identity Crisis",
            category: .event,
            publisher: "DC Comics",
            era: "Road to Infinite Crisis Era (2004)",
            years: "2004",
            issueCount: "7 issues",
            creators: "Brad Meltzer · Rags Morales",
            tagline: "Every secret identity has a fatal weakness.",
            synopsis: "When Sue Dibny, wife of the Elongated Man, is murdered inside a locked apartment, the Justice League's hunt for the killer exposes a buried secret about mind-wipes that shatters trust among DC's greatest heroes.",
            whyRead: "An emotionally charged superhero whodunit that directly set the dominoes falling toward Infinite Crisis.",
            keyCharacters: ["Elongated Man", "Green Arrow", "Batman", "Zatanna", "Deathstroke"],
            readingOrder: [
                "Era Context: Post-Crisis DC Universe (references classic Satellite-Era JLA history)",
                "Main Event: Identity Crisis #1–7",
                "Direct Fallout: Fractures trust in the Justice League → Countdown to Infinite Crisis → Infinite Crisis (2005)"
            ],
            relatedIDs: ["infinite-crisis", "crisis-on-infinite-earths", "batman-long-halloween"],
            wikipediaTitle: "Identity Crisis (DC Comics)",
            coverPalette: (0x3D4966, 0x12131A)
        ),
        WikiComicEntry(
            id: "forever-evil",
            title: "Forever Evil",
            category: .event,
            publisher: "DC Comics",
            era: "The New 52 Era · Post-Trinity War",
            years: "2013–2014",
            issueCount: "7 issues",
            creators: "Geoff Johns · David Finch",
            tagline: "The Justice League is gone. Only Lex Luthor and the villains can save Earth.",
            synopsis: "When the evil Crime Syndicate of Earth-3 conquers the planet and traps the Justice League, Lex Luthor assembles a reluctant squad—Batman, Catwoman, Captain Cold, Black Manta, Sinestro, and Bizarro—to take Earth back.",
            whyRead: "Gleefully entertaining villain-protagonist heist adventure with peak Lex Luthor and Captain Cold moments.",
            keyCharacters: ["Lex Luthor", "Captain Cold", "Bizarro", "Ultraman", "Batman"],
            readingOrder: [
                "Era Build-Up: Flashpoint (2011) → Justice League (New 52) #1–21 → Trinity War crossover",
                "Main Event: Forever Evil #1–7 interleaved with Justice League #24–29",
                "Aftermath: Lex Luthor joins the Justice League → leads into Darkseid War (Justice League #40–50)"
            ],
            relatedIDs: ["flashpoint", "blackest-night", "dark-nights-metal"],
            wikipediaTitle: "Forever Evil",
            coverPalette: (0x542E78, 0x12101A)
        ),
        WikiComicEntry(
            id: "dark-nights-death-metal",
            title: "Dark Nights: Death Metal",
            category: .event,
            publisher: "DC Comics",
            era: "Snyder Metal Saga Finale (Pre-Infinite Frontier)",
            years: "2020–2021",
            issueCount: "7 issues",
            creators: "Scott Snyder · Greg Capullo",
            tagline: "Chainsaw-wielding Wonder Woman fights to remake the DC Multiverse.",
            synopsis: "With Earth remade into a heavy-metal hellscape ruled by the Batman Who Laughs and Perpetua, Wonder Woman, Batman, and Superman rally every hero across DC history for a surreal, sky-shattering encore.",
            whyRead: "Maximalist, celebratory DC continuity rock opera that capped off Snyder and Capullo's decade-long partnership.",
            keyCharacters: ["Wonder Woman", "Batman", "Superman", "The Darkest Knight", "Wally West"],
            readingOrder: [
                "Essential Prerequisites: Dark Nights: Metal (2017) → Justice League: No Justice → Justice League (2018) #1–39 → Hell Arisen #1–4",
                "Main Event: Dark Nights: Death Metal #1–7 + Trinity Crisis / Speed Metal / Multiverse's End",
                "Aftermath: Restores DC's full timeline and launches Infinite Frontier (2021)"
            ],
            relatedIDs: ["dark-nights-metal", "batman-snyder-capullo", "crisis-on-infinite-earths"],
            wikipediaTitle: "Dark Nights: Death Metal",
            coverPalette: (0x8F243B, 0x0E0E14)
        ),
        WikiComicEntry(
            id: "batman-no-mans-land",
            title: "Batman: No Man's Land",
            category: .event,
            publisher: "DC Comics",
            era: "1990s Post-Crisis Gotham Crossover Era",
            years: "1999",
            issueCount: "Year-long crossover",
            creators: "Bob Gale · Greg Rucka · Alex Maleev & more",
            tagline: "After a catastrophic earthquake, the US government cuts Gotham off from the map.",
            synopsis: "Blowing the bridges and declaring Gotham City a quarantine zone, the federal government abandons millions of survivors to gang warlords—leaving Batman, Oracle, Gordon, and Cassandra Cain to reclaim the city block by block.",
            whyRead: "Gritty survival storytelling that introduced Cassandra Cain (Batgirl) and inspired The Dark Knight Rises.",
            keyCharacters: ["Batman", "James Gordon", "Oracle", "Cassandra Cain", "Two-Face"],
            readingOrder: [
                "Direct Prelude: Batman: Cataclysm (earthquake) → Aftershock → Road to No Man's Land",
                "Main Event: Batman: No Man's Land Vol. 1–4 (spans Batman, Detective Comics, Shadow of the Bat, Legends of the Dark Knight)",
                "Aftermath: Rebuilt Gotham leads directly into Bruce Wayne: Murderer?, Gotham Central & Batman: Hush"
            ],
            relatedIDs: ["gotham-central", "batman-year-one", "batman-long-halloween"],
            wikipediaTitle: "Batman: No Man's Land",
            coverPalette: (0x543828, 0x120F0E)
        ),
        WikiComicEntry(
            id: "spider-verse",
            title: "Spider-Verse",
            category: .event,
            publisher: "Marvel Comics",
            era: "Dan Slott Spider-Man Era (Post-Superior Spider-Man)",
            years: "2014–2015",
            issueCount: "Event crossover",
            creators: "Dan Slott · Olivier Coipel · Giuseppe Camuncoli",
            tagline: "Every Spider-Man ever created must unite to survive the Inheritors.",
            synopsis: "When Morlun and his dimension-hopping vampire family begin hunting Spider-Totems across every parallel Earth, Peter Parker teams up with Miles Morales, Spider-Gwen, Superior Spider-Man, and Spider-Ham to fight back.",
            whyRead: "Joyful multiversal team-up that launched Spider-Gwen into stardom and inspired the Oscar-winning Spider-Verse films.",
            keyCharacters: ["Peter Parker", "Miles Morales", "Spider-Gwen", "Superior Spider-Man", "Morlun"],
            readingOrder: [
                "Direct Lead-In: Superior Spider-Man #1–33 → Edge of Spider-Verse #1–5 (Spider-Gwen's debut)",
                "Main Event: Amazing Spider-Man (2014) #9–15 (optional tie-ins: Spider-Verse #1–2, Scarlet Spiders)",
                "Aftermath: Launches Spider-Gwen (2015), Web Warriors, and sequels Spider-Geddon & End of the Spider-Verse"
            ],
            relatedIDs: ["ultimate-spider-man", "spider-man-blue", "secret-wars-2015"],
            wikipediaTitle: "Spider-Verse",
            coverPalette: (0xC92434, 0x151B38)
        ),
        WikiComicEntry(
            id: "absolute-carnage",
            title: "Absolute Carnage",
            category: .event,
            publisher: "Marvel Comics",
            era: "Donny Cates Venom / Symbiote Saga (Act 2)",
            years: "2019",
            issueCount: "5 issues",
            creators: "Donny Cates · Ryan Stegman",
            tagline: "Everyone who has ever worn a symbiote is now a target.",
            synopsis: "Resurrected as a fanatic herald of Knull, Cletus Kasady tears through New York hunting every hero and civilian who ever bonded with a symbiote—forcing Eddie Brock and Spider-Man into a bloody, desperate alliance.",
            whyRead: "Relentless horror-action energy and the direct prologue to King in Black.",
            keyCharacters: ["Venom (Eddie Brock)", "Carnage", "Spider-Man", "Miles Morales", "Norman Osborn"],
            readingOrder: [
                "Direct Lead-In: Venom (2018) #1–15 → Web of Venom: Carnage Born & Cult of Carnage",
                "Main Event: Absolute Carnage #1–5 interleaved with Venom #17–20",
                "Direct Sequel: Venom #21–30 (Venom Island / Venom Beyond) → King in Black (2020)"
            ],
            relatedIDs: ["king-in-black", "spider-verse", "immortal-hulk"],
            wikipediaTitle: "Absolute Carnage",
            coverPalette: (0xA8161E, 0x0C0B10)
        ),

        // ============================================================
        // ADDITIONAL RUNNING SERIES & ONGOING EPICS (+18 -> 34 total)
        // ============================================================
        WikiComicEntry(
            id: "the-walking-dead",
            title: "The Walking Dead",
            category: .series,
            publisher: "Image Comics",
            era: "Complete Image Survival Epic (193 Issues)",
            years: "2003–2019",
            issueCount: "193 issues",
            creators: "Robert Kirkman · Tony Moore · Charlie Adlard",
            tagline: "How many hours are in a day when you don't spend half of them watching television?",
            synopsis: "Waking from a coma into a world overrun by the undead, small-town deputy Rick Grimes leads a constantly shifting band of survivors through brutal human factions—from the Governor to Negan—trying to rebuild civilization.",
            whyRead: "Unflinching black-and-white character drama that redefined independent comic book longevity.",
            keyCharacters: ["Rick Grimes", "Carl Grimes", "Michonne", "Negan", "Glenn"],
            readingOrder: [
                "Compendium 1–2: #1–96 (Atlanta, Prison, Governor & Road to Alexandria)",
                "Compendium 3–4: #97–193 (Negan / All Out War, The Whisperers & Commonwealth Finale)"
            ],
            relatedIDs: ["invincible", "y-the-last-man", "something-is-killing"],
            wikipediaTitle: "The Walking Dead (comic book)",
            coverPalette: (0x544D44, 0x121212)
        ),
        WikiComicEntry(
            id: "hawkeye-fraction",
            title: "Hawkeye (Fraction & Aja)",
            category: .series,
            publisher: "Marvel Comics",
            era: "Marvel NOW! Street-Level Classic (2012–2015)",
            years: "2012–2015",
            issueCount: "22 issues",
            creators: "Matt Fraction · David Aja · Annie Wu",
            tagline: "What does an Avenger without superpowers do on his days off?",
            synopsis: "Between saving the world, bruised archer Clint Barton tries to defend his Brooklyn apartment neighbors from the Tracksuit Mafia alongside fellow Hawkeye Kate Bishop and a pizza-loving golden retriever named Lucky.",
            whyRead: "Stylish graphic design, deadpan comedy, and Eisner-winning formal experiments (including an entire issue from the dog's POV).",
            keyCharacters: ["Clint Barton", "Kate Bishop", "Lucky the Pizza Dog", "Tracksuit Mafia"],
            readingOrder: [
                "Complete Standalone Run: Hawkeye (2012) #1–22 + Annual #1 (reads cleanly with zero tie-ins)"
            ],
            relatedIDs: ["daredevil-bendis", "ms-marvel-wilson", "the-vision"],
            wikipediaTitle: "Hawkeye (2012 comic book)",
            coverPalette: (0x6B2E94, 0x161021)
        ),
        WikiComicEntry(
            id: "daredevil-bendis",
            title: "Daredevil (Bendis & Maleev)",
            category: .series,
            publisher: "Marvel Comics",
            era: "Marvel Knights / 2000s Noir Era",
            years: "2001–2006",
            issueCount: "56 issues",
            creators: "Brian Michael Bendis · Alex Maleev",
            tagline: "The tabloids just outed Matt Murdock as Daredevil.",
            synopsis: "After a federal agent leaks Matt Murdock's secret identity to the press, Daredevil's life turns into a gripping, rain-drenched crime saga as mobsters, federal prosecutors, and Kingpin close in on Hell's Kitchen.",
            whyRead: "Gritty neo-noir art and snappy dialogue that stands shoulder-to-shoulder with Frank Miller's legendary run.",
            keyCharacters: ["Daredevil", "Foggy Nelson", "Ben Urich", "Kingpin", "Milla Donovan"],
            readingOrder: [
                "Optional Predecessor: Daredevil: Guardian Devil (#1–8) & Parts of a Hole (#9–15)",
                "Core Run: Daredevil (1998) #26–50 & #56–81 (Underboss → Out → Lowlife → King of Hell's Kitchen → The Murdock Papers)",
                "Direct Sequel: Ed Brubaker's Daredevil (#82–119, The Devil in Cell-Block D)"
            ],
            relatedIDs: ["daredevil-born-again", "gotham-central", "ultimate-spider-man"],
            wikipediaTitle: "Daredevil (1998 comic book)",
            coverPalette: (0x8A1A1E, 0x120E10)
        ),
        WikiComicEntry(
            id: "thor-god-of-thunder",
            title: "Thor: God of Thunder",
            category: .series,
            publisher: "Marvel Comics",
            era: "Marvel NOW! · Jason Aaron Thor Saga (Act 1)",
            years: "2012–2014",
            issueCount: "25 issues",
            creators: "Jason Aaron · Esad Ribić",
            tagline: "Three Thors from three eras unite against the God Butcher.",
            synopsis: "Following young brash Viking Thor, present-day Avenger Thor, and ancient All-Father King Thor at the end of time, all three must stop Gorr—a mortal scarred by tragedy who has spent millennia slaughtering gods.",
            whyRead: "Esad Ribić's breathtaking painted art turns Gorr the God Butcher into one of Marvel's finest modern epics.",
            keyCharacters: ["Thor", "Gorr the God Butcher", "Old King Thor", "Loki", "Jane Foster"],
            readingOrder: [
                "Act 1: Thor: God of Thunder #1–11 (God Butcher & Godbomb) → #12–25 (Accursed / Last Days of Midgard)",
                "Act 2: Original Sin (2014) → Thor (2014) #1–8 & The Mighty Thor (Jane Foster)",
                "Act 3 Finale: Thor (2018) #1–11 → War of the Realms #1–6 → King Thor #1–4"
            ],
            relatedIDs: ["war-of-the-realms", "secret-wars-2015", "silver-surfer-requiem"],
            wikipediaTitle: "Thor: God of Thunder",
            coverPalette: (0x2B588F, 0x101420)
        ),
        WikiComicEntry(
            id: "fantastic-four-hickman",
            title: "Fantastic Four / FF (Hickman)",
            category: .series,
            publisher: "Marvel Comics",
            era: "Dark Reign / Heroic Age · Hickman Saga (Act 1)",
            years: "2009–2012",
            issueCount: "60+ issues",
            creators: "Jonathan Hickman · Dale Eaglesham · Steve Epting",
            tagline: "Solve everything.",
            synopsis: "When Reed Richards discovers the interdimensional Council of Reeds, Marvel's First Family is swept into an unforgettable saga of time travel, the Future Foundation, Franklin and Valeria Richards, and the ultimate sacrifice.",
            whyRead: "Combines grand cosmic sci-fi with deep family warmth—and lays the emotional foundation for Secret Wars (2015).",
            keyCharacters: ["Mister Fantastic", "Invisible Woman", "Human Torch", "The Thing", "Valeria Richards"],
            readingOrder: [
                "Opening Prologue: Dark Reign: Fantastic Four #1–5",
                "Core Run: Fantastic Four #570–588 (Solve Everything & Three) → FF #1–23 interleaved with Fantastic Four #600–611",
                "Direct Continuation: Leads thematically & emotionally into Hickman's Avengers & Secret Wars (2015)"
            ],
            relatedIDs: ["hickman-avengers", "secret-wars-2015", "doctor-strange-triumph-torment"],
            wikipediaTitle: "Fantastic Four",
            coverPalette: (0x1B63B8, 0x0E1B33)
        ),
        WikiComicEntry(
            id: "batman-snyder-capullo",
            title: "Batman (Snyder & Capullo)",
            category: .series,
            publisher: "DC Comics",
            era: "The New 52 Batman Flagship Era (2011–2016)",
            years: "2011–2016",
            issueCount: "52 issues",
            creators: "Scott Snyder · Greg Capullo",
            tagline: "Beware the Court of Owls, that watches all the time.",
            synopsis: "From uncovering the ancient secret society hiding inside Gotham's architecture in The Court of Owls through Death of the Family, Zero Year, and Endgame, Snyder and Capullo redefine Batman for the modern era.",
            whyRead: "Consistently gripping, accessible from Issue #1, and packed with iconic Greg Capullo artwork.",
            keyCharacters: ["Batman", "The Court of Owls", "The Joker", "Alfred Pennyworth", "Nightwing"],
            readingOrder: [
                "Era Context: Fresh New 52 launch after Flashpoint (zero prerequisites needed)",
                "Core Arcs: Court of Owls (#1–11) → Death of the Family (#13–17) → Zero Year (#21–33) → Endgame (#35–40) → Superheavy (#41–51)",
                "Direct Continuation: Leads into Dark Nights: Metal (2017)"
            ],
            relatedIDs: ["dark-nights-metal", "batman-year-one", "batman-hush"],
            wikipediaTitle: "Batman: The Court of Owls",
            coverPalette: (0x2D384A, 0x0C0F14)
        ),
        WikiComicEntry(
            id: "swamp-thing-moore",
            title: "Saga of the Swamp Thing",
            category: .series,
            publisher: "DC Comics",
            era: "Pre-Vertigo DC Gothic Horror Era (1984–1987)",
            years: "1984–1987",
            issueCount: "45 issues",
            creators: "Alan Moore · Stephen Bissette · John Totleben",
            tagline: "He was never a man turned into a monster—he was a plant who dreamed he was a man.",
            synopsis: "With one jaw-dropping issue ('The Anatomy Lesson'), Alan Moore reinvented Swamp Thing into an elemental gothic horror and ecological romance—introducing John Constantine along the way.",
            whyRead: "The watershed run that birthed DC's Vertigo imprint and proved mainstream horror comics could be pure poetry.",
            keyCharacters: ["Swamp Thing", "Abby Arcane", "John Constantine", "Anton Arcane", "Floronic Man"],
            readingOrder: [
                "Core Run: Saga of the Swamp Thing #20–64 (Vol. 1 The Anatomy Lesson through Vol. 6 Reunion)",
                "Crossovers: Issue #46 ties into Crisis on Infinite Earths; debuts John Constantine (#37)"
            ],
            relatedIDs: ["the-sandman", "watchmen", "immortal-hulk"],
            wikipediaTitle: "Swamp Thing",
            coverPalette: (0x246B38, 0x0E1A12)
        ),
        WikiComicEntry(
            id: "green-lantern-johns",
            title: "Green Lantern (Geoff Johns)",
            category: .series,
            publisher: "DC Comics",
            era: "Post-Infinite Crisis → New 52 Green Lantern Saga",
            years: "2004–2013",
            issueCount: "100+ issues",
            creators: "Geoff Johns · Ivan Reis · Doug Mahnke · Ethan Van Sciver",
            tagline: "One emerald ring expands into the entire Emotional Spectrum.",
            synopsis: "Resurrecting Hal Jordan in Green Lantern: Rebirth, Geoff Johns builds an epic nine-year space opera introducing the Red, Orange, Yellow, Blue, Indigo, and Violet Lantern Corps leading into Sinestro Corps War and Blackest Night.",
            whyRead: "The gold standard of superhero worldbuilding—transforming Green Lantern into DC's premier cosmic franchise.",
            keyCharacters: ["Hal Jordan", "Sinestro", "Atrocitus", "Larfleeze", "Saint Walker"],
            readingOrder: [
                "Act 1: Green Lantern: Rebirth #1–6 → No Fear → Revenge of the Green Lanterns",
                "Act 2: Sinestro Corps War (2007) → Rage of the Red Lanterns → Agent Orange → Blackest Night (2009)",
                "Act 3: Brightest Day → War of the Green Lanterns → New 52 Green Lantern #1–20 (Wrath of the First Lantern)"
            ],
            relatedIDs: ["sinestro-corps-war", "blackest-night", "flashpoint"],
            wikipediaTitle: "Green Lantern (comic book)",
            coverPalette: (0x1A8F4A, 0x0B1A12)
        ),
        WikiComicEntry(
            id: "moon-knight-lemire",
            title: "Moon Knight (Lemire & Smallwood)",
            category: .series,
            publisher: "Marvel Comics",
            era: "All-New, All-Different Marvel (2016–2017)",
            years: "2016–2017",
            issueCount: "14 issues",
            creators: "Jeff Lemire · Greg Smallwood",
            tagline: "Marc Spector wakes up in a psychiatric hospital—and nothing is what it seems.",
            synopsis: "Trapped inside a surreal asylum where Egyptian god Khonshu whispers that New York is being invaded, Marc Spector must reconcile his fractured identities—Steven Grant, Jake Lockley, and Moon Knight—to escape.",
            whyRead: "Dazzling page layouts, shifting art styles per persona, and the direct inspiration for the Disney+ Moon Knight series.",
            keyCharacters: ["Marc Spector / Moon Knight", "Steven Grant", "Jake Lockley", "Khonshu", "Marlene"],
            readingOrder: [
                "Complete Standalone Run: Moon Knight (2016) #1–14 (Lunatic → Reincarnations → Birth and Death)",
                "Optional Predecessor: Moon Knight (2014) #1–6 by Warren Ellis & Declan Shalvey"
            ],
            relatedIDs: ["descender", "mister-miracle", "the-vision"],
            wikipediaTitle: "Moon Knight",
            coverPalette: (0x54688A, 0x10131C)
        ),
        WikiComicEntry(
            id: "ms-marvel-wilson",
            title: "Ms. Marvel (G. Willow Wilson)",
            category: .series,
            publisher: "Marvel Comics",
            era: "Post-Infinity / All-New Marvel Era (2014–2019)",
            years: "2014–2019",
            issueCount: "57 issues",
            creators: "G. Willow Wilson · Adrian Alphona · Takeshi Miyazawa",
            tagline: "Jersey City superhero fangirl Kamala Khan gets polymorph powers overnight.",
            synopsis: "Balancing high-school drama, Avengers fanfiction, and her tight-knit Pakistani-American family, teenager Kamala Khan takes up the mantle of her idol Captain Marvel to protect Jersey City.",
            whyRead: "Bursting with charm, wit, and expressive visual gags—easily one of Marvel's most lovable modern debut runs.",
            keyCharacters: ["Kamala Khan (Ms. Marvel)", "Bruno Carrelli", "Nakia Bahadir", "Lockjaw"],
            readingOrder: [
                "Origin Context: Terrigen Mist cloud released during Infinity (2013)",
                "Core Run: Ms. Marvel (2014) #1–19 (Vol. 1 No Normal through Last Days of Secret Wars)",
                "Continuation: Ms. Marvel (2015) #1–38 & Champions (2016)"
            ],
            relatedIDs: ["ultimate-spider-man", "hawkeye-fraction", "scott-pilgrim"],
            wikipediaTitle: "Ms. Marvel (Kamala Khan)",
            coverPalette: (0xC92C4A, 0x1B264F)
        ),
        WikiComicEntry(
            id: "astonishing-x-men",
            title: "Astonishing X-Men",
            category: .series,
            publisher: "Marvel Comics",
            era: "Mid-2000s Post-Morrison X-Men Era",
            years: "2004–2008",
            issueCount: "25 issues",
            creators: "Joss Whedon · John Cassaday",
            tagline: "Back in classic costumes, the X-Men confront a 'cure' for mutation.",
            synopsis: "Cyclops, Emma Frost, Wolverine, Beast, and Kitty Pryde face a pharmaceutical cure for the mutant gene, a shock resurrection, and the alien Breakworld in a razor-sharp four-arc run.",
            whyRead: "Crisp widescreen John Cassaday artwork and snappy team banter make this the easiest modern X-Men entry point.",
            keyCharacters: ["Cyclops", "Emma Frost", "Kitty Pryde", "Wolverine", "Colossus"],
            readingOrder: [
                "Optional Predecessor: New X-Men by Grant Morrison (#114–154)",
                "Core Run: Astonishing X-Men (2004) #1–24 + Giant-Size Astonishing X-Men #1 (Gifted → Dangerous → Torn → Unstoppable)",
                "Era Note: Runs alongside House of M (2005) while staying self-contained"
            ],
            relatedIDs: ["uncanny-x-men", "planetary", "house-of-x-powers-of-x"],
            wikipediaTitle: "Astonishing X-Men",
            coverPalette: (0xC9981A, 0x1A1E33)
        ),
        WikiComicEntry(
            id: "descender",
            title: "Descender",
            category: .series,
            publisher: "Image Comics",
            era: "Creator-Owned Image Sci-Fi/Fantasy Duology",
            years: "2015–2018",
            issueCount: "32 issues",
            creators: "Jeff Lemire · Dustin Nguyen",
            tagline: "A young android boy wakes up in a galaxy that outlawed all robots.",
            synopsis: "Ten years after colossal planet-sized robots called Harvesters devastated the galaxy, naive companion bot TIM-21 awakens on a remote mining colony—and becomes the most hunted machine in the universe.",
            whyRead: "Every single page is hand-painted by Dustin Nguyen in breathtaking, ethereal watercolors.",
            keyCharacters: ["TIM-21", "Dr. Jin Quon", "Telsa", "Bandit", "Driller"],
            readingOrder: [
                "Part 1 (Sci-Fi): Descender #1–32 (Vol. 1 Tin Stars through Vol. 6 The Machine War)",
                "Part 2 (Fantasy Sequel): Ascender #1–18 (set 10 years later)"
            ],
            relatedIDs: ["saga", "moon-knight-lemire", "paper-girls"],
            wikipediaTitle: "Descender (comics)",
            coverPalette: (0x2E7A9C, 0x111A26)
        ),
        WikiComicEntry(
            id: "deadly-class",
            title: "Deadly Class",
            category: .series,
            publisher: "Image Comics",
            era: "Creator-Owned Image 1980s Crime Drama (56 Issues)",
            years: "2014–2022",
            issueCount: "56 issues",
            creators: "Rick Remender · Wes Craig",
            tagline: "1987 San Francisco—a secret high school for the world's top crime families.",
            synopsis: "Recruited off the streets into King's Dominion Atelier of the Deadly Arts, homeless teen Marcus Lopez tries to survive punk cliques, mob heirs, and ruthless exams where failing a class means death.",
            whyRead: "Kinetic, punk-rock paneling by Wes Craig and raw 1980s coming-of-age angst that never pulls a punch.",
            keyCharacters: ["Marcus Lopez", "Saya Kuroki", "Maria Salazar", "Willie Lewis", "Master Lin"],
            readingOrder: [
                "Complete Sequential Run: Deadly Class #1–56 (Vol. 1 Reagan Youth through Vol. 12 A Fond Farewell)"
            ],
            relatedIDs: ["black-science", "paper-girls", "scott-pilgrim"],
            wikipediaTitle: "Deadly Class",
            coverPalette: (0xB82442, 0x12101A)
        ),
        WikiComicEntry(
            id: "black-science",
            title: "Black Science",
            category: .series,
            publisher: "Image Comics",
            era: "Creator-Owned Image Multiverse Sci-Fi (43 Issues)",
            years: "2013–2019",
            issueCount: "43 issues",
            creators: "Rick Remender · Matteo Scalera",
            tagline: "A broken multiverse machine drops a scientist's family across chaotic dimensions.",
            synopsis: "Anarchist scientist Grant McKay builds the Pillar to punch through parallel realities, only for sabotage to send him, his kids, and his crew hurtling randomly through frog-warrior jungles, steampunk trenches, and dying worlds.",
            whyRead: "Matteo Scalera's blistering speed-lines and vivid pulp-sci-fi colors make every issue feel like a rollercoaster.",
            keyCharacters: ["Grant McKay", "Sara McKay", "Pia McKay", "Kadir", "Shawn"],
            readingOrder: [
                "Complete Sequential Run: Black Science #1–43 (Vol. 1 How to Fall Forever through Vol. 9 No Authority But Yourself)"
            ],
            relatedIDs: ["deadly-class", "east-of-west", "saga"],
            wikipediaTitle: "Black Science (comics)",
            coverPalette: (0xD45A1A, 0x161229)
        ),
        WikiComicEntry(
            id: "paper-girls",
            title: "Paper Girls",
            category: .series,
            publisher: "Image Comics",
            era: "Creator-Owned Image Time-Travel Mystery (30 Issues)",
            years: "2015–2019",
            issueCount: "30 issues",
            creators: "Brian K. Vaughan · Cliff Chiang",
            tagline: "Four 12-year-old newspaper delivery girls stumble into a war between time travelers.",
            synopsis: "In the early morning hours after Halloween 1988 in suburban Ohio, Erin, Mac, KJ, and Tiffany uncover a bizarre machine in a basement and get swept across decades of past and future history.",
            whyRead: "Sharp nostalgia without sentimentality, electric neon colors by Matt Wilson, and four fiercely memorable leads.",
            keyCharacters: ["Erin Tieng", "Mac Coyle", "KJ Brandman", "Tiffany Quilkin"],
            readingOrder: [
                "Complete Sequential Run: Paper Girls #1–30 (Vol. 1–6 / Complete Story Edition)"
            ],
            relatedIDs: ["saga", "y-the-last-man", "locke-and-key"],
            wikipediaTitle: "Paper Girls",
            coverPalette: (0xC9387D, 0x141838)
        ),
        WikiComicEntry(
            id: "locke-and-key",
            title: "Locke & Key",
            category: .series,
            publisher: "IDW Publishing",
            era: "IDW Dark Fantasy Horror (Complete 6 Volumes)",
            years: "2008–2013",
            issueCount: "37 issues (6 volumes)",
            creators: "Joe Hill · Gabriel Rodríguez",
            tagline: "Every magical key inside Keyhouse unlocks an impossible power—and a lurking evil.",
            synopsis: "After their father's brutal murder, the three Locke siblings move into their ancestral New England mansion, discovering enchanted keys that open minds, turn people into ghosts, and tempt a sinister entity trapped in the wellhouse.",
            whyRead: "Precision mystery plotting and richly detailed architectural art make this one of the finest modern horror-fantasy comics.",
            keyCharacters: ["Tyler Locke", "Kinsey Locke", "Bode Locke", "Dodge"],
            readingOrder: [
                "Complete Sequential Run: Vol. 1 Welcome to Lovecraft → Vol. 2 Head Games → Vol. 3 Crown of Shadows",
                "Second Half: Vol. 4 Keys to the Kingdom → Vol. 5 Clockworks → Vol. 6 Alpha & Omega"
            ],
            relatedIDs: ["something-is-killing", "hellboy", "the-sandman"],
            wikipediaTitle: "Locke & Key",
            coverPalette: (0x346E78, 0x12161E)
        ),
        WikiComicEntry(
            id: "the-wicked-and-the-divine",
            title: "The Wicked + The Divine",
            category: .series,
            publisher: "Image Comics",
            era: "Creator-Owned Image Urban Fantasy (45 Issues)",
            years: "2014–2019",
            issueCount: "45 issues",
            creators: "Kieron Gillen · Jamie McKelvie",
            tagline: "Every 90 years, twelve gods reincarnate as pop stars. In two years, they are all dead.",
            synopsis: "Superfan Laura Wilson gets drawn into the dazzling, dangerous inner circle of the Pantheon—reincarnated deities like Lucifer, Amaterasu, and Baal who command sold-out arenas while hiding a deadly conspiracy.",
            whyRead: "Sleek, razor-sharp fashion illustration, pop-music energy, and a smart twist-filled mystery about fame and mortality.",
            keyCharacters: ["Laura Wilson", "Lucifer", "Amaterasu", "Ananke", "Baal"],
            readingOrder: [
                "Complete Sequential Run: The Wicked + The Divine #1–45 + historical specials (Vol. 1 The Faust Act through Vol. 9 Okay)"
            ],
            relatedIDs: ["judgment-day", "the-sandman", "saga"],
            wikipediaTitle: "The Wicked + The Divine",
            coverPalette: (0xA8247A, 0x140E21)
        ),
        WikiComicEntry(
            id: "gotham-central",
            title: "Gotham Central",
            category: .series,
            publisher: "DC Comics",
            era: "Post-No Man's Land / Pre-Infinite Crisis Gotham",
            years: "2003–2006",
            issueCount: "40 issues",
            creators: "Ed Brubaker · Greg Rucka · Michael Lark",
            tagline: "The Wire set inside the Gotham City Police Department.",
            synopsis: "Focused entirely on the ordinary detectives of Gotham's Major Crimes Unit, this grounded procedural explores what it actually takes to investigate murders in a city terrorized by Mr. Freeze, Joker, and Two-Face while Batman stays in the shadows.",
            whyRead: "Masterclass crime writing and moody noir art—proving the best Gotham stories don't even need Batman on every page.",
            keyCharacters: ["Renee Montoya", "Crispus Allen", "Marcus Driver", "Maggie Sawyer", "Two-Face"],
            readingOrder: [
                "Era Context: Set in rebuilt Gotham after Batman: No Man's Land; concludes just before Infinite Crisis",
                "Complete Sequential Run: Gotham Central #1–40 (In the Line of Duty → Half a Life → Unresolved Targets → Corrigan)"
            ],
            relatedIDs: ["batman-year-one", "daredevil-bendis", "batman-no-mans-land"],
            wikipediaTitle: "Gotham Central",
            coverPalette: (0x3D4C5E, 0x0E1218)
        )
    ]
}
