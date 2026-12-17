local ADDON, ns = ...

-- The accents for Italian speakers: a Italian dialect in each English
-- one's role rather than its swaps translated. Used when Glyphic is in Italian.
local Accent = ns.Accent
if not Accent then return end

local DIALECTS = {
    -- Nano: lombardo di montagna, sapore bergamasco (pota, l'è, ghe, mé/té), caloroso.
    dwarf = {
        swaps = {
            [10] = {
                ["sì"] = "sé", no = "nò", ciao = "ciau", amico = "amìs", amici = "amìs",
                ragazzo = "bocia", ragazza = "tusa", ragazzi = "fioi", bambino = "bocia",
                bambini = "fioi", bene = "bén", davvero = "dabon", veramente = "dabon",
                accidenti = "pota", cavolo = "pota", mare = "mar",
            },
            [25] = {
                ["è"] = "l'è", ["c'è"] = "gh'è", ci = "ghe", non = "no", io = "mé",
                tu = "té", me = "mé", te = "té", lui = "lü", noi = "nóter", voi = "vóter",
                niente = "nagòt", nulla = "nagòt", tutto = "töt", tutti = "töcc",
                casa = "cà", oggi = "incö", adesso = "adès", ora = "adès", ancora = "amò",
                dove = "indóe", quando = "quand", bello = "bèl", bella = "bèla",
                buono = "bù", buona = "bùna", molto = "tant", fratello = "fradèl",
                anche = "pò a", ["così"] = "isé",
            },
            [45] = {
                soldi = "danée", denaro = "danée", lavoro = "laurà", lavorare = "laurà",
                mangiare = "mangià", bere = "bif", birra = "bira", vino = "vì",
                acqua = "aqua", fiume = "fiöm", gente = "gent", testa = "crapa",
                uomo = "òm", donna = "dòna", freddo = "frècc", fuoco = "föch",
                pane = "pà", formaggio = "formài", montagna = "möntagna",
            },
        },
        patterns = {
            { "are$", "à", 20 },                 -- mangià, andà
            { "ire$", "ì", 25 },                 -- dormì, partì
            { "ato$", "àt", 40 },                -- mangiàt, parlàt
            { "zione$", "ziù", 50 },             -- situaziù
        },
        tails = { ", pota!", ", neh?", " Pota, l'è isé.", " Polenta e vino per tutti!",
                  ", te lo dico mé." },
    },

    -- Troll: napoletano cantilenante e rilassato ('o, 'a, mo', jamme, è overo), rispettoso.
    troll = {
        swaps = {
            [10] = {
                ciao = "uè", salve = "uè", il = "'o", lo = "'o", la = "'a", i = "'e",
                gli = "'e", le = "'e", un = "nu", uno = "nu", una = "na",
                amico = "cumpagno", amici = "cumpagni", bambino = "criaturo",
                bambini = "criature", molto = "assaje", tanto = "assaje",
                davvero = "overo", vero = "overo", ["più"] = "cchiù",
            },
            [25] = {
                non = "nun", questo = "chisto", questa = "chesta", quello = "chillo",
                quella = "chella", qui = "ccà", qua = "ccà", ["lì"] = "llà", ["là"] = "llà",
                adesso = "mo'", ora = "mo'", oggi = "oje", domani = "dimane",
                sempre = "sempe", andiamo = "jamme", andare = "jì", vado = "vaco",
                ["così"] = "accussì", tutti = "tutte", ["perché"] = "pecché",
                dove = "addò", quando = "quanno", come = "comme", so = "saccio",
                anche = "pure", con = "cu", per = "pe'", ci = "ce", ["c'è"] = "ce sta",
            },
            [45] = {
                soldi = "sorde", fretta = "pressa", piccolo = "piccerillo",
                piccola = "piccerella", mangiare = "magnà", bere = "vevere",
                fratello = "frate", sorella = "sora", mamma = "mammà", fare = "fa'",
                dire = "dicere", sapere = "sapé",
                del = "d'o", della = "d'a", nel = "dint'o", nella = "dint'a",
                al = "a 'o", alla = "a 'a", dal = "d'o", dalla = "d'a",
            },
            [70] = {
                di = "'e", mangiato = "magnato", piove = "chiove", ragazza = "guagliona",
            },
        },
        patterns = {
            { "are$", "à", 30 },                 -- magnà, cantà
            { "ire$", "ì", 40 },                 -- durmì, venì
            { "nd", "nn", 50 },                  -- munno, granne, annà
        },
        tails = { ", è overo.", " Jamme, jà!", ", uè!", ", rispetto.",
                  ", nun te preoccupà." },
    },

    -- Orco: italiano rozzo e spezzato, senza articoli, verbi all'infinito.
    orc = {
        swaps = {
            [10] = {
                ciao = "lok'tar", salve = "lok'tar", ["sì"] = "zug zug", ok = "dabu",
                grazie = "dabu", amico = "compagno", amici = "compagni",
                umano = "rosapelle", umani = "rosapelli",
            },
            [30] = {
                io = "me", sono = "essere", sei = "essere", ["è"] = "essere",
                siamo = "essere", siete = "essere", ero = "essere", era = "essere",
                ["c'è"] = "esserci", ho = "avere", hai = "avere", ha = "avere",
                abbiamo = "avere", hanno = "avere", aveva = "avere", vado = "andare",
                vai = "andare", va = "andare", andiamo = "andare", vanno = "andare",
                vieni = "venire", viene = "venire", voglio = "volere", vuoi = "volere",
                vuole = "volere", posso = "potere", puoi = "potere", ["può"] = "potere",
                faccio = "fare", fai = "fare", fa = "fare", penso = "pensare",
                credo = "credere", so = "sapere", sai = "sapere", sa = "sapere",
                dico = "dire", vedo = "vedere", combatto = "combattere",
                vinceremo = "vincere", andremo = "andare", faremo = "fare",
            },
            [45] = {
                il = "", lo = "", la = "", i = "", gli = "", le = "", un = "", uno = "",
                una = "", al = "a", alla = "a", del = "di", della = "di", dal = "da",
                dalla = "da", nel = "in", nella = "in", davvero = "", veramente = "",
                molto = "tanto",
            },
            [55] = {
                nemico = "preda", nemici = "prede", uccidere = "schiacciare",
                combattere = "spaccare", morire = "crepare", debole = "molle",
                forte = "potente", bene = "forte", guerriero = "grunt",
                guerrieri = "grunt", casa = "tana", vincere = "schiacciare",
                codardo = "smidollato", piccolo = "moccioso",
            },
        },
        patterns = {
            { "^l'", "", 20 },                   -- l'Alleanza -> Alleanza
            { "^un'", "", 25 },                  -- un'ascia -> ascia
            { "^[dn]ell'", "", 25 },             -- dell'Orda -> Orda
            { "^all'", "a ", 25 },               -- all'acqua -> a acqua
        },
        tails = { ", zug zug.", " Lok'tar ogar!", ", dabu.", " Per l'Orda!",
                  " Sangue e tuono!" },
    },

    -- Draenei: italiano morbido, formale e un po' arcaico, con la erre arrotata.
    draenei = {
        swaps = {
            [10] = {
                ciao = "salute a te", salve = "salute a te", arrivederci = "a ben rivederci",
                ["sì"] = "certamente", ok = "sia pure",
            },
            [25] = {
                ma = "tuttavia", molto = "assai", tanto = "assai", adesso = "ora",
                oggi = "quest'oggi", davvero = "invero", veramente = "invero",
                penso = "ritengo", pensare = "ritenere", guarda = "osserva",
                guardare = "osservare", casa = "dimora", presto = "tra breve",
                subito = "senza indugio", nemico = "avversario", nemici = "avversari",
                bello = "splendido", bella = "splendida",
                qui = "in questo luogo", capisco = "comprendo", capire = "comprendere",
                soldi = "denari", forse = "chissà", problema = "affanno",
                parlare = "conversare",
            },
        },
        patterns = {
            { "r+", "rr", 40 },                  -- perrché, semprre, Luce dell'orriente
        },
        tails = { ", che la Luce ti guidi.", " Che i naaru veglino su di te.",
                  ", in verità.", ", certamente.", ", non è un prroblema." },
    },

    -- Goblin: romanesco di strada, sempre di fretta (aò, daje, mo', 'sto, sordi, er).
    goblin = {
        swaps = {
            [10] = {
                ciao = "aò", salve = "aò", amico = "socio", amici = "soci",
                soldi = "sordi", denaro = "contante", il = "er", i = "li", un = "'n",
                uno = "'n", una = "'na", questo = "'sto", questa = "'sta",
                questi = "'sti", queste = "'ste", adesso = "mo'", ora = "mo'",
                non = "nun", niente = "gnente", nulla = "gnente",
            },
            [30] = {
                lavoro = "affare", lavorare = "sgobbà", molto = "'na cifra",
                tanto = "'na cifra", davvero = "davero", buono = "bono", buona = "bona",
                andiamo = "annamo", ragazzo = "regazzino", ragazzi = "regazzi",
                bambino = "pupo", bambini = "pupi", mangiare = "magnà", bere = "beve",
                birra = "bira", fretta = "prescia", subito = "de corsa",
                capo = "capoccia", testa = "capoccia", rubare = "fregà",
                fare = "fà", dire = "dì", per = "pe'", con = "co'", del = "der",
                al = "ar", nel = "ner", sul = "sur", dal = "dar", capisci = "ce stai",
            },
            [55] = {
                fantastico = "'na bomba", bellissimo = "'na bomba",
                stupido = "tontolone", strano = "strambo", grande = "grosso",
                parlare = "chiacchierà", guarda = "ammazza, guarda",
            },
        },
        patterns = {
            { "([aeiou])gli([aeiou])", "%1j%2", 30 },        -- fijo, mejo, famija
            { "nd", "nn", 40 },                              -- quanno, monno
            { "are$", "à", 45 },                             -- magnà, annà
            { "l([bcdfgmnpqstvz])", "r%1", 50 },             -- arto, vorta, dorce
        },
        tails = { " Capito?", " Il tempo è denaro!", ", daje!", ", aò.",
                  ", affare fatto." },
    },

    -- Gilneano: italiano borghese dell'Ottocento, compito e un po' antiquato.
    gilnean = {
        swaps = {
            [10] = {
                ["sì"] = "certamente", no = "niente affatto", ciao = "i miei omaggi",
                salve = "i miei ossequi", ok = "benissimo",
                accidenti = "perbacco", cavolo = "caspita", cazzo = "perdindirindina",
                merda = "corbezzoli", wow = "perbacco",
            },
            [25] = {
                molto = "oltremodo", tanto = "oltremodo", davvero = "invero",
                veramente = "invero", adesso = "al presente", oggi = "quest'oggi",
                presto = "di qui a poco", subito = "immantinente", spesso = "sovente",
                certo = "certamente", forse = "per avventura", borsa = "borsetta",
            },
            [45] = {
                soldi = "quattrini", denaro = "quattrini", casa = "dimora",
                bello = "grazioso", bella = "graziosa", strano = "bizzarro",
                strana = "bizzarra", stupido = "sciocco", stupida = "sciocca",
                uomo = "signore", donna = "signora", bambini = "fanciulli",
                ragazzi = "giovanotti", amico = "caro amico", amica = "cara amica",
                lavoro = "impiego", mangiare = "desinare", bere = "sorseggiare",
                gente = "brava gente", divertente = "esilarante",
                bellissimo = "magnifico", grande = "ragguardevole",
            },
        },
        patterns = {},
        tails = { ", perbacco!", ", invero.", " Caspita!", ", di grazia.",
                  ", se non le dispiace." },
    },

    -- Kultirano: veneziano di mare (xe, ostrega, schei, ciò, babordo e tribordo).
    kultiran = {
        swaps = {
            [10] = {
                ciao = "bondì", salve = "bondì", buongiorno = "bondì", amico = "amigo",
                amici = "amighi", gruppo = "equipaggio", squadra = "ciurma",
                capo = "paròn", capitano = "capitàn", arrivederci = "bon vento",
                addio = "bon vento",
            },
            [30] = {
                ["è"] = "xe", ["c'è"] = "ghe xe", ci = "ghe", molto = "un saco",
                tanto = "un saco", adesso = "desso", ora = "desso", oggi = "ancùo",
                niente = "gnente", dove = "indove", cosa = "cossa", ["così"] = "cussì",
                questo = "sto", questa = "sta", sinistra = "babordo", destra = "tribordo",
                cucina = "cambusa", pavimento = "ponte", stanza = "cabina", casa = "ca'",
                ragazzo = "putèl", ragazza = "putèla", bambino = "putèo",
                bambini = "putèi", ragazzi = "fioi", io = "mi", tu = "ti",
                noi = "noialtri", voi = "voialtri", ho = "go", ha = "ga",
                abbiamo = "gavemo", non = "no", ["perché"] = "parché",
                andiamo = "andemo", vado = "vago", vieni = "vien", con = "co",
                gente = "zente", buono = "bon", buona = "bona", taverna = "ostaria",
                prendere = "ciapàr", birra = "bira", davvero = "dasseno",
                alla = "a la", dalla = "da la", della = "de la", nella = "ne la",
                ["l'acqua"] = "l'aqua",
            },
            [50] = {
                soldi = "schei", perso = "alla deriva", persa = "alla deriva",
                persi = "alla deriva", stanco = "sbatùo", stanca = "sbatùa",
                stupido = "marinaio d'acqua dolce", calma = "bonaccia",
                tempesta = "burrasca", cibo = "rancio", mangiare = "magnàr",
                bere = "bévar", acqua = "aqua", partire = "salpare",
            },
        },
        patterns = {
            { "zione$", "sion", 45 },            -- situasion, colasion
            { "ato$", "à", 50 },                 -- andà, stà, magnà
            { "([aei])re$", "%1r", 55 },         -- andar, saver, dormir
        },
        tails = { ", ostrega!", ", ciò.", " Bon vento!", " Per le maree!",
                  ", in bonaccia o in burrasca." },
    },

    -- Vrykul: italiano arcaico ed epico, sapore dantesco (codesto, altresì, giammai).
    vrykul = {
        swaps = {
            [10] = {
                no = "nego", ciao = "salute e onore", salve = "salute e onore",
                salute = "skål", uccidere = "trucidare", molto = "assai", tanto = "assai",
                adesso = "omai", mai = "giammai", questo = "codesto", questa = "codesta",
                questi = "codesti", queste = "codeste", anche = "altresì",
                ma = "ma pur",
            },
            [30] = {
                morire = "cader in battaglia", muore = "cade in battaglia",
                bere = "tracannare", birra = "cervogia", combattere = "guerreggiare",
                forte = "possente", davvero = "in verità", veramente = "in verità",
                oggi = "in questo dì", qui = "quivi", ["là"] = "colà", ["lì"] = "colà",
                presto = "tosto", subito = "tosto", dove = "ove", sempre = "sempremai",
                quando = "allorché", niente = "nulla", spada = "lama", capo = "jarl",
                casa = "sala", uomo = "mortale", uomini = "mortali",
            },
            [55] = {
                nemico = "nimico", nemici = "nimici", amici = "compagni d'arme",
                gloria = "gloria eterna", giorno = "dì", fratello = "fratel",
                ["perché"] = "per qual cagione", paura = "tema", ["città"] = "cittade",
                ["verità"] = "veritade", ["libertà"] = "libertade",
            },
        },
        patterns = {
            { "([aei])re$", "%1r", 40 },         -- andar, veder, morir
            { "ione$", "ion", 50 },              -- ragion, passion
        },
        tails = { ", per gli antenati!", " Skål!", ", e così sia.",
                  " Che le saghe lo cantino!", " Per Odyn!" },
    },

    -- Pirata: filibustiere all'italiana (all'arrembaggio, mozzo, per mille balene).
    pirate = {
        swaps = {
            [10] = {
                ciao = "ohilà", salve = "ohilà", amico = "compare", amici = "filibustieri",
                soldi = "dobloni", denaro = "bottino", tesoro = "bottino",
                capitano = "capitan", capo = "capitan", ragazzo = "mozzo",
                ragazzi = "mozzi", bambino = "mozzo", bambini = "mozzi",
            },
            [25] = {
                molto = "maledettamente", tanto = "maledettamente", squadra = "ciurma",
                barca = "scialuppa", nemico = "cane rognoso", nemici = "cani rognosi",
                attaccare = "arrembare", attacchiamo = "arrembiamo", parlare = "ciarlare",
                uccidere = "infilzare", ladro = "filibustiere", ladri = "filibustieri",
                vino = "grog", bere = "tracannare", cibo = "rancio", sotto = "sottocoperta",
                borsa = "scarsella", taverna = "bettola", gente = "marmaglia",
            },
            [55] = {
                accidenti = "per mille balene", cavolo = "corpo di mille bombarde",
                cazzo = "per mille balene", merda = "corpo di mille bombarde",
                idiota = "testa di stoppa", morire = "finire in pasto ai pesci",
                pazzo = "matto da legare", fermi = "ammainate",
            },
        },
        patterns = {
            { "([aei])re$", "%1r", 40 },         -- arrembar, salpar, navigar
        },
        tails = { ", per mille balene!", " All'arrembaggio!",
                  ", corpo di mille bombarde!", " Yo-ho-ho!", ", e una bottiglia di rum!" },
    },

    -- Leggenda vivente: solo code, nel gergo dei ragazzi e delle live.
    legend = {
        tails = {
            "Top.",
            "Ci sta.",
            "Spacca.",
            "Che flex.",
            "Raga.",
            "Bella lì.",
            "Sto morendo.",
            "Cringe? Mai.",
            "Leggenda vivente, ve lo dico io.",
            "Fidati.",
            "Big brain.",
            "Lasciatemi cucinare.",
            "Al primo colpo.",
            "Easy.",
            "GG.",
            "W enorme.",
            "Che bomba.",
            "Ancora in forma.",
            "Fatto apposta.",
            "Prego.",
            "Chat, era figo?",
            "Non ce n'è per nessuno.",
            ", giuro.",
            ", ovviamente.",
            ", zero sbatti.",
            "*fa il flex*",
            "*annuisce con saggezza*",
        },
    },
}

for id, def in pairs(DIALECTS) do Accent.AddLocale("itIT", id, def) end
