local ADDON, ns = ...

-- The accents for Spanish speakers: a Spanish dialect in each English
-- one's role rather than its swaps translated. Used when Glyphic is in Spanish.
local Accent = ns.Accent
if not Accent then return end

local DIALECTS = {
    -- Enano: castellano de montaña con sabor asturleonés (ye, pa, mu, -u final, sidra).
    dwarf = {
        swaps = {
            [10] = {
                ["sí"] = "sí, ho", no = "nun", hola = "ei", amigo = "guaje", amiga = "guaja",
                amigos = "guajes", amigas = "guajes", ["niño"] = "guaje", ["niña"] = "guaja",
                ["niños"] = "guajes", ["niñas"] = "guajes", chico = "guaje", chica = "guaja",
                ["pequeño"] = "pequeñín", ["pequeña"] = "pequeñina", poco = "poquín",
                poca = "poquina", cerveza = "sidra", cervezas = "sidras",
            },
            [25] = {
                es = "ye", ["está"] = "ta", ["están"] = "tan", estoy = "toi",
                ["estás"] = "tas", para = "pa", muy = "mu", nada = "na", todo = "tó",
                todos = "tóos", todas = "tóes", mucho = "munchu", mucha = "muncha",
                muchos = "munchos", muchas = "munches", las = "les", ["también"] = "tamién",
                ahora = "agora", mismo = "mesmo", ["así"] = "asina", hay = "hai",
                ["dónde"] = "ónde", donde = "onde", hoy = "güei", nosotros = "nós",
                vosotros = "vós", pues = "pos",
            },
            [45] = {
                hacer = "facer", hace = "fai", hago = "faigo", hablar = "falar",
                habla = "fala", hambre = "fame", hierro = "fierro", hijo = "fíu",
                hija = "fía", mujer = "muyer", trabajo = "trabayu", trabajar = "trabayar",
                comer = "xintar", comida = "xinta",
                llover = "orbayar", madre = "ma", padre = "pá", beber = "echar un culín",
                taberna = "sidrería", tabernas = "sidrerías", vaso = "culín",
            },
            [70] = {
                joder = "ay, mi madre", mierda = "rediós", hostia = "rediós",
            },
        },
        patterns = {
            { "ado$", "áu", 30 },                -- cansáu, pasáu
            { "ad$", "á", 35 },                  -- verdá, ciudá
            { "ed$", "é", 35 },                  -- usté, paré
            { "ud$", "ú", 35 },                  -- salú
            { "^(..+)o$", "%1u", 55 },           -- bonitu, ríu, monte -> igual
        },
        tails = { ", ho.", ", ta claro.", " ¡Y a escanciar sidra!", ", ye lo que hai.",
                  ", a la fuerza." },
    },

    -- Trol: español caribeño (s final aspirada o perdida, r -> l, pa', asere, chévere).
    troll = {
        swaps = {
            [10] = {
                amigo = "asere", amiga = "asere", amigos = "aseres", amigas = "aseres",
                hola = "wepa", genial = "chévere", bonito = "chévere", bonita = "chévere",
                guay = "chévere", ["niño"] = "nene", ["niña"] = "nena", ["niños"] = "nenes",
                ["niñas"] = "nenas", porque = "poique", para = "pa'", dinero = "billete",
            },
            [25] = {
                ["está"] = "'tá", estoy = "'toy", ["estás"] = "'tás", ["están"] = "'tán",
                estamos = "'tamo'", nosotros = "nosotro'", todo = "to'", todos = "to'",
                todas = "to'", nada = "na'", pues = "pue'", verdad = "veldá", usted = "usté",
                ustedes = "ustede'", ["también"] = "tambié'", muy = "bien", mucha = "un chorro de",
                muchos = "un chorro de", muchas = "un chorro de",
                mira = "mira, mira", oye = "oye, oye",
            },
            [45] = {
                trabajo = "brete", trabajar = "bretear", chico = "chamaco", chica = "chamaca",
                comida = "jama", comer = "jamar", fiesta = "rumba", problema = "lío",
                ["espíritu"] = "loa", ["espíritus"] = "loa",
                cerveza = "fría", cervezas = "fría'",
            },
            [70] = {
                vamos = "vamo'", somos = "somo'", tenemos = "tenemo'", ["sabes"] = "sabe'",
            },
        },
        patterns = {
            { "ado$", "ao", 30 },                                   -- cansao, pasao
            { "ad$", "á", 35 },                                     -- veldá, ciudá
            { "([aeiou])s$", "%1'", 40 },                           -- lo' río', la' casa'
            { "(\195[\161\169\173\179\186])s$", "%1'", 40 },        -- má', despué'
            { "s([bcdfgklmnpqtvz])", "h%1", 60 },                   -- ehto, mihmo, bohque
            { "r([bcdfgjklmnpqstvz])", "l%1", 65 },                 -- puelta, fuelte
            { "r$", "l", 70 },                                      -- comel, ganal
        },
        tails = { ", asere.", ", oíste.", ", con respeto.", ", tú sabe'.",
                  " Que los loa te cuiden." },
    },

    -- Orco: español rudo y roto, sin artículos y con verbos en infinitivo.
    orc = {
        swaps = {
            [10] = {
                hola = "lok'tar", ["sí"] = "zug zug", vale = "dabu", ok = "dabu",
                gracias = "dabu", amigo = "camarada", amiga = "camarada",
                amigos = "camaradas", amigas = "camaradas", humano = "piel rosada",
                humanos = "pieles rosadas", humana = "piel rosada", humanas = "pieles rosadas",
            },
            [30] = {
                soy = "ser", eres = "ser", es = "ser", somos = "ser", sois = "ser", son = "ser",
                estoy = "estar", ["estás"] = "estar", ["está"] = "estar", estamos = "estar",
                ["están"] = "estar", voy = "ir", vas = "ir", va = "ir", vamos = "ir",
                van = "ir", quiero = "querer", quieres = "querer", quiere = "querer",
                puedo = "poder", puedes = "poder", puede = "poder", tengo = "tener",
                tienes = "tener", tiene = "tener", creo = "creer", pienso = "pensar",
                ["sé"] = "saber", sabes = "saber", sabe = "saber", hay = "haber",
                hago = "hacer", haces = "hacer", hace = "hacer", vienes = "venir",
                viene = "venir", era = "ser", fue = "ser",
            },
            [45] = {
                el = "", la = "", los = "", las = "", un = "", una = "", unos = "",
                unas = "", del = "de", al = "a", muy = "mucho", bastante = "mucho",
            },
            [55] = {
                enemigo = "bicho", enemigos = "bichos", matar = "aplastar",
                mata = "aplasta", luchar = "machacar", pelear = "machacar",
                cobarde = "gusano", cobardes = "gusanos", guerrero = "bruto",
                guerrera = "bruta", guerreros = "brutos", ["pequeño"] = "canijo",
                ["pequeña"] = "canija", casa = "guarida", ganar = "vencer",
                dinero = "oro", comer = "tragar", comida = "carne", morir = "palmar",
            },
        },
        patterns = {},
        tails = { ", zug zug.", " ¡Lok'tar ogar!", ", dabu.", " ¡Sangre y trueno!",
                  " ¡Por la Horda!" },
    },

    -- Draenei: español suave, formal y algo arcaico, con la erre bien vibrada.
    draenei = {
        swaps = {
            [10] = {
                hola = "saludos", ["adiós"] = "que la Luz te guarde", amigo = "camarada",
                amiga = "camarada", amigos = "camaradas", amigas = "camaradas",
                gracias = "mi gratitud", vale = "de acuerdo", ok = "de acuerdo",
            },
            [25] = {
                pero = "mas", muy = "sumamente", mucho = "harto", mucha = "harta",
                muchos = "hartos", muchas = "hartas", ahora = "en este instante",
                ["también"] = "asimismo", pienso = "considero",
                mira = "contempla", mirar = "contemplar", casa = "morada",
                gente = "concurrencia", bonito = "hermoso", bonita = "hermosa",
                ["rápido"] = "presto", ["rápida"] = "presta", pronto = "en breve",
                enemigo = "adversario", enemigos = "adversarios", genial = "admirable",
                problema = "contratiempo", ["aquí"] = "en este lugar", entiendo = "comprendo",
                dinero = "peculio", taberna = "posada", irme = "partir", ["así"] = "de este modo",
            },
        },
        patterns = {
            { "r+", "rr", 40 },                  -- crreo, rrío, ganarr
        },
        tails = { ", así es.", ", en verdad.", " Que la Luz te guarde.",
                  ", no es problema.", ", naturalmente." },
    },

    -- Goblin: jerga callejera madrileña, siempre con prisa y pensando en la pasta.
    goblin = {
        swaps = {
            [10] = {
                dinero = "parné", oro = "parné", monedas = "pelas", amigo = "colega",
                amiga = "colega", amigos = "colegas", amigas = "colegas", hola = "ey",
                genial = "guay", bonito = "guay", bonita = "guay", gente = "peña",
            },
            [30] = {
                trabajo = "curro", trabajar = "currar", muy = "súper",
                mucho = "mazo", mucha = "mazo", muchos = "mazo", muchas = "mazo",
                comida = "jamancia", comer = "papear", casa = "queli", cerveza = "birra",
                cervezas = "birras", dormir = "sobar", entiendes = "pillas",
                entiendo = "pillo", entender = "pillar", ["increíble"] = "flipante",
                jefe = "jefazo", jefa = "jefaza", robar = "mangar", hablar = "largar",
                taberna = "tasca", tabernas = "tascas", nada = "ná", para = "pa",
                ahora = "ya mismo",
            },
            [55] = {
                guardia = "madero", guardias = "maderos", ["policía"] = "madera",
                chico = "chaval", chica = "chavala", ["niño"] = "crío", ["niña"] = "cría",
                ["niños"] = "críos", loco = "pirado", loca = "pirada", caro = "por las nubes",
                hombre = "pavo", mujer = "piba",
            },
        },
        patterns = {
            { "ado$", "ao", 40 },                -- pasao, flipao
            { "d$", "z", 55 },                   -- verdaz, ustez, Madriz
        },
        tails = { " ¿Vale?", " El tiempo es oro, ¿eh?", ", en plan.", ", fijo.",
                  " ¡Trato hecho!" },
    },

    -- Gilneano: español culto del siglo XIX, cortés y anticuado.
    gilnean = {
        swaps = {
            [10] = {
                ["sí"] = "ciertamente", hola = "muy buenas tenga", vale = "sea",
                ok = "sea", gracias = "mil gracias", mierda = "cáspita",
                joder = "caramba", hostia = "recórcholis", vaya = "vaya por Dios",
            },
            [25] = {
                muy = "sumamente", mucho = "no poco", mucha = "no poca",
                muchos = "no pocos", muchas = "no pocas", ahora = "al presente",
                ["también"] = "asimismo", pero = "empero", creo = "tengo para mí",
                pronto = "en breve", ["rápido"] = "raudo", ["rápida"] = "rauda",
                ["aquí"] = "en este paraje",
            },
            [45] = {
                dinero = "numerario", casa = "residencia", genial = "de primer orden",
                bonito = "primoroso", bonita = "primorosa", raro = "singular",
                rara = "singular", hombre = "caballero", hombres = "caballeros",
                mujer = "dama", mujeres = "damas", ["niños"] = "chiquillos",
                amigo = "estimado amigo", amiga = "estimada amiga", trabajo = "menester",
                beber = "brindar", loco = "chiflado", loca = "chiflada", taberna = "fonda",
                bolsa = "faltriquera", gente = "concurrencia", buena = "excelente",
                bueno = "excelente",
            },
        },
        patterns = {},
        tails = { ", a fe mía.", ", pardiez.", " ¡Válgame el cielo!", ", ciertamente.",
                  ", si me permite la observación." },
    },

    -- Kultirano: castellano de la costa gallega, con morriña y vocabulario de a bordo.
    kultiran = {
        swaps = {
            [10] = {
                hola = "boas", ["adiós"] = "buena mar", ["sí"] = "pues sí",
                amigo = "compañero", amiga = "compañera", amigos = "compañeros",
                amigas = "compañeras", izquierda = "babor", derecha = "estribor",
                jefe = "patrón",
                jefa = "patrona", ["capitán"] = "patrón", capitana = "patrona",
            },
            [30] = {
                muy = "moi", mucho = "moito", mucha = "moita", muchos = "moitos",
                muchas = "moitas", ["también"] = "tamén", ahora = "agora",
                entonces = "logo", pues = "pois", ["pequeño"] = "pequeniño",
                ["pequeña"] = "pequeniña", poco = "poquiño", poca = "poquiña",
                cocina = "cambuza", cama = "litera", suelo = "puente", barco = "cascarón",
            },
            [50] = {
                perdido = "a la deriva", perdida = "a la deriva", cansado = "sin resuello",
                cansada = "sin resuello", dinero = "jornal", ["niño"] = "rapaz",
                ["niña"] = "rapaza", ["niños"] = "rapaces", comida = "pitanza",
                tormenta = "galerna", nostalgia = "morriña", lluvia = "chuvia",
                llover = "orballar", trabajo = "choio", trabajar = "faenar", tonto = "pailán",
                tonta = "pailana", irse = "levar anclas", agua = "auga", hoy = "hoxe",
            },
        },
        patterns = {
            { "ito$", "iño", 60 },               -- boniño, cerquiño
            { "ita$", "iña", 60 },               -- casiña
            { "itos$", "iños", 60 },
            { "itas$", "iñas", 60 },
        },
        tails = { " ¿E logo?", " ¡Buena mar!", ", que hay mar de fondo.", " ¡Por las mareas!",
                  ", pois." },
    },

    -- Vrykul: castellano antiguo y épico (vos, otrosí, fablar, fijo, mesnada).
    vrykul = {
        swaps = {
            [10] = {
                ["sí"] = "ja", hola = "salve", gracias = "skål", ["tú"] = "vos",
                eres = "sois", tienes = "tenéis", vienes = "venís", quieres = "queréis",
                puedes = "podéis", sabes = "sabéis", ["también"] = "otrosí",
                muy = "asaz", y = "e",
            },
            [30] = {
                hacer = "facer", hace = "face", hablar = "fablar", habla = "fabla",
                hijo = "fijo", hija = "fija", hierro = "fierro", hermoso = "fermoso",
                hermosa = "fermosa", hambre = "fambre", hasta = "fasta", ahora = "agora",
                ["aquí"] = "acá", pronto = "aína", ["rápido"] = "aína",
                ["así"] = "ansí", mujer = "mugier", dijo = "dixo",
            },
            [55] = {
                dinero = "tesoro", beber = "beber hidromiel",
                taberna = "sala de hidromiel", luchar = "batallar", pelear = "batallar",
                matar = "dar muerte", morir = "caer en batalla", guerrero = "mesnadero",
                guerrera = "mesnadera", guerreros = "mesnaderos", amigo = "compaño",
                amiga = "compaña", amigos = "compañeros de armas", jefe = "jarl",
                casa = "sala", enemigo = "contrario", enemigos = "contrarios",
                espada = "hoja", gloria = "gloria eterna", gente = "hueste",
            },
        },
        patterns = {
            { "([aeiou])j([aeiou])", "%1x%2", 65 },  -- dexar, lexos, baxo
        },
        tails = { ", por los ancestros.", " ¡Skål!", ", así sea.",
                  " ¡Que las sagas lo canten!", " ¡Por Odyn!" },
    },

    -- Pirata: jerga de filibustero (¡al abordaje!, grumete, rayos y centellas).
    pirate = {
        swaps = {
            [10] = {
                hola = "ah del barco", ["sí"] = "a la orden", dinero = "botín",
                monedas = "piezas de a ocho", tesoro = "botín",
                amigo = "camarada", amiga = "camarada", amigos = "camaradas",
                amigas = "camaradas", jefe = "capitán", jefa = "capitana",
            },
            [25] = {
                muy = "condenadamente", cerveza = "jarra de ron", cervezas = "jarras de ron",
                enemigo = "bellaco", enemigos = "bellacos", atacar = "abordar",
                atacamos = "abordamos", matar = "pasar por la quilla", ["niño"] = "grumete",
                ["niña"] = "grumete", ["niños"] = "grumetes", chico = "grumete",
                chica = "grumete", gente = "tripulación",
                barco = "bajel", taberna = "cantina", robar = "saquear", hablar = "parlotear",
                comida = "manduca", para = "pa",
            },
            [55] = {
                idiota = "marinero de agua dulce", tonto = "marinero de agua dulce",
                tonta = "marinera de agua dulce", mierda = "rayos y centellas",
                joder = "por mil demonios", vaya = "rayos", morir = "criar malvas",
                bolsa = "faltriquera", barcos = "bajeles",
            },
        },
        patterns = {
            { "ado$", "ao", 50 },                -- condenao, pasao
        },
        tails = { ", por mil demonios.", " ¡Al abordaje!", ", rayos y centellas.",
                  " ¡Yo-ho-ho!", ", y una botella de ron." },
    },

    -- Leyenda viviente: solo coletillas, en jerga de chavales y de streams.
    legend = {
        tails = {
            "Literal.",
            "Qué fuerte.",
            "Tremendo.",
            "Es un mood.",
            "Random.",
            "Me renta.",
            "Sin más.",
            "Fácil.",
            "GG.",
            "A la primera.",
            "Nivelazo.",
            "Brutal.",
            "De locos.",
            "Mítico.",
            "Una W enorme.",
            "Lo he petado.",
            "Sigo en forma.",
            "Cero dudas.",
            "De nada.",
            "Era a propósito.",
            "Confía en mí, soy leyenda.",
            "Chat, ¿eso ha sido épico?",
            "Dejadme cocinar.",
            ", lo prometo.",
            ", en plan.",
            ", literal.",
            "*hace el flex*",
            "*asiente con sabiduría*",
        },
    },
}

for id, def in pairs(DIALECTS) do Accent.AddLocale("esES", id, def) end
