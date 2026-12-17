local ADDON, ns = ...

-- The accents for German speakers: a German dialect in each English
-- one's role rather than its swaps translated. Used when Glyphic is in German.
local Accent = ns.Accent
if not Accent then return end

local DIALECTS = {
    -- Zwerg: derbes, herzliches Alpenbairisch (i, net, mia, a bisserl, freilich).
    dwarf = {
        swaps = {
            [10] = {
                ich = "i", nicht = "net", nichts = "nix", ja = "jo", nein = "na",
                hallo = "servus", hi = "servus", ["tschüss"] = "pfiat di",
                ["tschüs"] = "pfiat di", bisschen = "bisserl", ["bißchen"] = "bisserl",
                ["natürlich"] = "freilich", sicher = "freilich", klar = "freilich",
                freund = "Spezl", freunde = "Spezln", junge = "Bua", jungs = "Buam",
                ["mädchen"] = "Madl", kind = "Kindl",
            },
            [25] = {
                wir = "mia", mir = "mia", mich = "mi", dich = "di", sich = "si",
                dir = "dia", ist = "is", sind = "san", ein = "a", eine = "a",
                einen = "an", einem = "am", einer = "ana", kein = "koa", keine = "koane",
                keinen = "koan", das = "des", was = "wos", mit = "mid", auch = "aa",
                noch = "no", schon = "scho", aber = "aba", oder = "oda",
                ["über"] = "iba", habe = "hab", haben = "ham", hat = "hod",
                hast = "host", glaube = "glaub", werden = "wern", wirklich = "wirkli",
                heute = "heit", leute = "Leit", immer = "oiwei", viel = "vui",
                viele = "vui", alle = "olle", alles = "ois", also = "oiso",
                mal = "amoi", einmal = "oamoi", jetzt = "jetz", wieder = "wieda",
                will = "wui", willst = "wuist", meinem = "meim", deinem = "deim",
            },
            [45] = {
                gut = "guad", guten = "guadn", gute = "guade", ["schön"] = "schee",
                ["schöne"] = "scheene", ["schöner"] = "scheena", ["schönen"] = "scheena",
                ["weiß"] = "woaß", ["heiß"] = "hoaß", zwei = "zwoa", klein = "kloa",
                kleine = "kloane", stein = "Stoa", kommst = "kimmst", kommt = "kimmt",
                komm = "kimm", holen = "hoin", gehen = "geh", beutel = "Beitl", sehr = "recht", etwas = "ebbas",
                geld = "Moos", kopf = "Schädl", ["müde"] = "hundsmiad",
            },
            [70] = {
                mist = "Kruzifix", verdammt = "Himmeherrgott", ["scheiße"] = "Sakra",
                dumm = "damisch", ["verrückt"] = "narrisch",
            },
        },
        patterns = {
            { "([dtzm])chen$", "%1erl", 20 },          -- Häuserl, Kätzerl
            { "^ge([bcdfkmnpstwz])", "g%1", 30 },       -- gmacht, gsagt, gwinnen
            { "eu", "ei", 35 },                         -- Beitl, teia, nei
            { "\195\182", "e", 40 },                    -- mechte (ö -> e)
            { "\195\188", "i", 40 },                    -- missn, Tir (ü -> i)
            { "^(..+[nmk])en$", "%1a", 50 },            -- gwinna, trinka, kenna
            { "^(..+ch)en$", "%1a", 50 },               -- macha, sucha
            { "^(..+[bdfgpstvwz])en$", "%1n", 50 },     -- redn, lebn, wissn
            { "(.)er$", "%1a", 55 },                    -- Wassa, imma, da
            { "^(..+[^aeiou])e$", "%1", 60 },           -- Tavern, Stub
        },
        tails = { ", gell?", ", freilich.", ", passt scho.", " Prost!",
                  ", Herrgott no amoi!" },
    },

    -- Troll: gemütliches, singendes Kölsch (isch, wat, dat, jut, janz), respektvoll.
    troll = {
        swaps = {
            [10] = {
                ich = "isch", mich = "misch", dich = "disch", euch = "üch",
                nicht = "nit", nichts = "nix", was = "wat", das = "dat", es = "et",
                ist = "es", ja = "jo", hallo = "tach", freund = "Fründ",
                freunde = "Fründe", leute = "Lück", kinder = "Pänz", sind = "sin",
                ["verrückt"] = "jeck", ["närrisch"] = "jeck",
            },
            [25] = {
                ein = "e", eine = "en", einen = "ene", der = "dä", den = "dä",
                dem = "däm", die = "de", und = "un", auf = "op", aus = "us",
                ["in"] = "en", zu = "zo", wir = "mir", mit = "met", vom = "vum",
                auch = "och", so = "esu", warum = "woröm", wieder = "widder",
                viel = "vill", heute = "hück", los = "loss", haus = "Huus",
                glaube = "jläuv", tag = "Daach", meinem = "mingem", mein = "ming",
                deinem = "dingem", dein = "ding",
            },
            [45] = {
                kommst = "küss", kommt = "kütt", kommen = "kumme", komm = "kumm",
                machen = "maache", macht = "mäht", gehen = "jonn", geht = "jeiht",
                gibt = "jitt", holen = "holle", schnell = "flöck",
                beutel = "Büggel", kopf = "Kopp", sehr = "janz", wirklich = "ech",
            },
        },
        patterns = {
            { "^g", "j", 20 },                                   -- jut, janz, Jeld
            { "^pf", "p", 30 },                                  -- Pääd, Plaster
            { "mpf", "mp", 30 },                                 -- kämpe
            { "pf", "pp", 30 },                                  -- Appel, Kopp
            { "([ie\164\182\188lrn])ch", "%1sch", 40 },          -- wirklisch, dursch
            { "^(...+)en$", "%1e", 50 },                         -- jewinne, maache
        },
        tails = { ", ne?", ", sach isch disch.", ", Respekt.", " Et kütt, wie et kütt.",
                  " Et hätt noch immer jot jejange." },
    },

    -- Ork: rau, abgehackt, gebrochen: keine Artikel, Verben im Infinitiv.
    orc = {
        swaps = {
            [10] = {
                hallo = "Lok'tar", hi = "Lok'tar", ja = "Zug zug", okay = "Dabu",
                ok = "Dabu", danke = "Dabu", freund = "Kamerad", freunde = "Kameraden",
                mensch = "Rosahäutling", menschen = "Rosahäutlinge",
            },
            [30] = {
                bin = "sein", bist = "sein", ist = "sein", sind = "sein", seid = "sein",
                war = "sein", waren = "sein", habe = "haben", hab = "haben",
                hast = "haben", hat = "haben", hatte = "haben", gehe = "gehen",
                gehst = "gehen", geht = "gehen", komme = "kommen", kommst = "kommen",
                kommt = "kommen", will = "wollen", willst = "wollen", kann = "können",
                kannst = "können", ["muss"] = "müssen", ["musst"] = "müssen",
                ["weiß"] = "wissen", glaube = "glauben", denke = "denken",
                mache = "machen", machst = "machen", macht = "machen",
                werde = "", wirst = "", wird = "", werden = "", nichts = "nix",
            },
            [45] = {
                der = "", die = "", den = "", dem = "", des = "", ein = "", eine = "",
                einen = "", einem = "", einer = "", sehr = "viel", wirklich = "",
            },
            [55] = {
                gut = "stark", toll = "mächtig", super = "mächtig", stark = "mächtig",
                feind = "Wurm", feinde = "Würmer", ["töten"] = "zermalmen",
                ["kämpfen"] = "prügeln", sterben = "verrecken", feigling = "Schwächling",
                klein = "mickrig", kleine = "mickrig", krieger = "Grunzer",
                haus = "Loch", taverne = "Saufhöhle", bier = "Gebräu",
            },
        },
        patterns = {
            { "^(..+[^aeiou])e$", "%1", 40 },           -- Tavern, Leut, heut
        },
        tails = { ", zug zug.", " Lok'tar ogar!", ", dabu.", " Blut und Donner!",
                  " Für die Horde!" },
    },

    -- Draenei: sanft, förmlich, leicht altertümlich, mit gerolltem "rr".
    draenei = {
        swaps = {
            [10] = {
                hallo = "Seid gegrüßt", hi = "Seid gegrüßt", ja = "gewiss",
                nein = "mitnichten", danke = "habt Dank", ["tschüss"] = "lebt wohl",
                ["tschüs"] = "lebt wohl", okay = "wohlan", ok = "wohlan",
                freunde = "Gefährten", leute = "Seelen", wir = "wir",
            },
            [25] = {
                sehr = "überaus", jetzt = "nun", heute = "an diesem Tage",
                immer = "stets", schnell = "geschwind", bald = "alsbald",
                warum = "weshalb", wirklich = "wahrhaftig", vielleicht = "womöglich",
                aber = "doch", auch = "ebenso", hier = "hierorts", klar = "gewiss",
                glaube = "spüre", denke = "erachte", verstehe = "begreife",
            },
            [45] = {
                ["schön"] = "lieblich", ["schöne"] = "liebliche",
                ["schöner"] = "lieblicher", ["schönen"] = "lieblichen",
                gut = "trefflich", toll = "wundervoll", super = "wundervoll",
                taverne = "Schenke", bier = "Gerstenbräu", problem = "Ungemach",
                geld = "Münzgeld", kinder = "Kleinen", traurig = "betrübt",
                feind = "Widersacher", feinde = "Widersacher",
            },
        },
        patterns = {
            { "r+", "rr", 40 },                          -- wirrklich, warrum
        },
        tails = { ", gewiss.", " Möge das Licht Euch leiten.",
                  " Mögen die Naaru über Euch wachen.", ", gewiss doch.",
                  ", ganz ohne Frage." },
    },

    -- Goblin: Berliner Schnauze (icke, wat, det, Kohle, keene), immer in Eile.
    goblin = {
        swaps = {
            [10] = {
                ich = "icke", nicht = "nich", nichts = "nüscht", was = "wat",
                das = "det", es = "et", ja = "jo", hallo = "tach", freund = "Kumpel",
                freunde = "Kumpels",
                gut = "dufte", toll = "knorke", super = "knorke",
            },
            [30] = {
                ein = "'n", eine = "'ne", einen = "'nen", kein = "keen", keine = "keene",
                keinen = "keenen", auch = "ooch", auf = "uff", mich = "mir",
                dich = "dir", ["weiß"] = "weeß", glaube = "gloobe", laufen = "loofen",
                kaufen = "koofen", verkaufen = "verkoofen", gucken = "kieken",
                guck = "kiek", schauen = "kieken", sehr = "voll", wirklich = "echt",
                ist = "is", zwei = "zwee", klein = "kleen", kleine = "kleene",
                eins = "eens", einmal = "eenmal",
            },
            [55] = {
                taverne = "Kneipe", bier = "Bierchen", kopf = "Dez", schnell = "fix", beutel = "Brustbeutel",
                arbeit = "Maloche", arbeiten = "malochen", reden = "quatschen",
                essen = "futtern", kaputt = "hin", ["verrückt"] = "bekloppt",
                dumm = "doof", chef = "Boss",
            },
        },
        patterns = {
            { "^g([aeiu])", "j%1", 30 },               -- jut, janz, jewinnen
            { "(.)er$", "%1a", 45 },                   -- imma, aba, Wassa
        },
        tails = { ", wa?", " Zeit ist Geld!", ", ick schwör.", ", allet klar.",
                  " Jeschäft is Jeschäft!", " Hauptsache, die Kohle stimmt!" },
    },

    -- Gilneer: gediegenes Bürgerdeutsch des 19. Jahrhunderts (fürwahr, Potztausend).
    gilnean = {
        swaps = {
            [10] = {
                ja = "allerdings", nein = "keineswegs", hallo = "habe die Ehre",
                hi = "habe die Ehre", ["tschüss"] = "empfehle mich",
                ["tschüs"] = "empfehle mich", okay = "sehr wohl", ok = "sehr wohl",
                danke = "verbindlichsten Dank", mist = "Potztausend",
                verdammt = "Potz Blitz", ["scheiße"] = "Donnerwetter",
            },
            [25] = {
                sehr = "überaus", wirklich = "fürwahr", jetzt = "nunmehr",
                heute = "heutigentags", klar = "selbstredend",
                ["natürlich"] = "selbstverständlich", schnell = "flugs", bald = "demnächst",
                warum = "weshalb", vielleicht = "womöglich", aber = "indes",
                auch = "gleichfalls", glaube = "vermute", sicher = "gewiss",
            },
            [45] = {
                geld = "Kapital", toll = "famos", super = "famos", cool = "famos",
                gut = "vortrefflich", schlecht = "miserabel", komisch = "kurios",
                seltsam = "kurios", taverne = "Wirtsstube", bier = "Gebräu",
                haus = "Anwesen", leute = "Herrschaften", kinder = "Gören",
                arbeit = "Mühsal", essen = "speisen", trinken = "zechen",
                dumm = "einfältig", ["verrückt"] = "übergeschnappt",
            },
        },
        patterns = {},
        tails = { ", fürwahr.", " Potztausend!", ", meiner Treu.", ", gewiss doch.",
                  ", wenn's beliebt." },
    },

    -- Kul Tiraner: Hamburger Seemannsplatt (Moin, dat, wat, nö, Backbord).
    kultiran = {
        swaps = {
            [10] = {
                hallo = "moin", hi = "moin", ja = "jo", nein = "nö",
                ["tschüss"] = "adschüss", ["tschüs"] = "adschüss", freund = "Maat",
                freunde = "Maaten", alle = "alle Mann", sehr = "bannig",
                ["kapitän"] = "Kaptein", chef = "Kaptein",
            },
            [30] = {
                ich = "ik", nicht = "nich", nichts = "nix", was = "wat", das = "dat",
                ist = "is", auch = "ook", kein = "keen", keine = "keene",
                klein = "lütt", kleine = "lütte", kinder = "Kinner", leute = "Lüüd",
                heute = "hüüt", glaube = "glööv", gut = "goot", wir = "wi",
                gehen = "gahn", ["verrückt"] = "tüdelig", reden = "schnacken", redest = "schnackst",
                sprechen = "schnacken", links = "backbord", rechts = "steuerbord",
                bald = "glieks", schnell = "fix", wirklich = "würklich",
            },
            [50] = {
                geld = "Heuergeld", taverne = "Kaschemme", ["küche"] = "Kombüse",
                essen = "futtern",
                betrunken = "voll wie 'ne Strandhaubitze", idiot = "Döspaddel",
                dummkopf = "Döspaddel", ["müde"] = "plattgeschippert",
                verloren = "auf Drift", haus = "Huus", wasser = "Water",
            },
        },
        patterns = {
            { "^st", "s-t", 20 },                       -- s-tolpern
            { "^sp", "s-p", 20 },                       -- s-pitzen
            { "^pf", "p", 40 },                         -- Peerd
            { "pf", "pp", 40 },                         -- Appel, Kopp
            { "([aou])chen$", "%1ken", 50 },            -- maken, koken
        },
        tails = { ", nech?", " Butter bei die Fische!", " Mast- und Schotbruch!",
                  " Immer 'ne Handbreit Wasser unterm Kiel!", ", dat sach ik dir." },
    },

    -- Vrykul: altertümlich, schwer und episch (fürwahr, gar, ward, Sippe).
    vrykul = {
        swaps = {
            [10] = {
                ja = "fürwahr", nein = "nimmer", hallo = "Seid gegrüßt",
                hi = "Seid gegrüßt", danke = "Skål", niemals = "nimmermehr",
                sehr = "gar", wurde = "ward", jetzt = "nun", wirklich = "wahrlich",
                immer = "immerdar", heute = "an diesem Tage",
            },
            [30] = {
                tod = "Heldentod", sterben = "im Kampf fallen",
                stirbt = "fällt im Kampf", bier = "Metgebräu", taverne = "Methalle",
                halle = "Methalle", gott = "Allvater", ["kämpfen"] = "streiten",
                stark = "mächtig", tapfer = "kühn", mutig = "kühn",
                gewinnen = "obsiegen", glaube = "wähne", verschwindet = "schwindet",
                warum = "weshalb",
            },
            [55] = {
                feigling = "Neiding", feiglinge = "Neidinge", feind = "Widersacher",
                feinde = "Widersacher", leute = "Mannen", familie = "Sippe",
                haus = "Langhaus", schwert = "Eisen", teil = "Theil", tal = "Thal",
                tun = "thun", tier = "Thier", mut = "Muth", rat = "Rath", fluss = "Strom", geld = "Silber",
                ["schön"] = "herrlich", ["schöner"] = "herrlicher",
                ["schöne"] = "herrliche", ["schönen"] = "herrlichen",
            },
        },
        patterns = {
            { "ei$", "ey", 40 },                        -- bey, frey, drey
        },
        tails = { ", fürwahr.", " Skål!", " Für den Allvater!", " Odyn wacht!",
                  ", bei den Ahnen!" },
    },

    -- Pirat: deutsches Piratengarn (Arrr, Ahoi, Landratte, Schiet).
    pirate = {
        swaps = {
            [10] = {
                hallo = "Ahoi", hi = "Ahoi", hey = "Arrr", ja = "aye",
                freund = "Kumpan", freunde = "Kumpane", geld = "Beutegold",
                gold = "Dublonen", ["kapitän"] = "Käpt'n", chef = "Käpt'n",
            },
            [25] = {
                ist = "is'", nicht = "nich'", ein = "'n", eine = "'ne", einen = "'nen",
                es = "'s", habe = "hab'", glaube = "glaub'", heute = "heut'",
                gerne = "gern'", sehr = "verflucht", wirklich = "beim Klabautermann",
                schnell = "hurtig", leute = "Seebären",
            },
            [55] = {
                bier = "Gesöff", taverne = "Spelunke", mist = "Schiet",
                ["scheiße"] = "Schiet", verdammt = "kielhol mich",
                idiot = "Leichtmatrose", dummkopf = "Leichtmatrose", feind = "Halunke",
                feinde = "Halunken", angreifen = "entern", ["töten"] = "versenken",
                stehlen = "plündern", essen = "mampfen", kinder = "Kielratten",
                beutel = "Beutesack",
            },
        },
        patterns = {
            { "([aeiouhlr])en$", "%1'n", 40 },          -- hol'n, geh'n, fahr'n
        },
        tails = { ", arrr.", " Ahoi!", " Klar zum Entern!", ", ihr Landratten!",
                  " Yo-ho-ho!" },
    },

    -- Lebende Legende: nur Sprüche, in Jugend- und Streamer-Slang.
    legend = {
        tails = {
            "Krass.",
            "Läuft.",
            "Wild.",
            "Safe.",
            "Sheesh.",
            "Gönn dir.",
            "Ehrlich jetzt.",
            "Ehrenmove.",
            "Erster Versuch.",
            "Easy.",
            "GG.",
            "Fetter W.",
            "Absoluter Banger.",
            "Hab's immer noch drauf.",
            "Sitzt.",
            "Bitte, gern geschehen.",
            "War Absicht.",
            "Lasst mich kochen.",
            "Chat, war das stabil?",
            "Stabil.",
            "Wie gemalt.",
            ", lowkey.",
            ", logisch.",
            "*macht den Flex*",
            "*nickt weise*",
        },
    },
}

for id, def in pairs(DIALECTS) do Accent.AddLocale("deDE", id, def) end
