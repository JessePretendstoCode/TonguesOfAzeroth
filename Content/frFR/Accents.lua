local ADDON, ns = ...

-- The accents for French speakers: a French dialect in each English one's
-- role rather than its swaps translated. Used when Glyphic is in French.
local Accent = ns.Accent
if not Accent then return end

-- Glyphic: French accents (frFR). Each one is a French dialect playing the role
-- the English accent plays, applied to what a French player types.
-- Loaded through ns.Accent.AddLocale("frFR", id, def).
local FRENCH = {
    -- Nain : français rural des montagnes, saveur auvergnate (che chuis, ch'est,
    -- pochible), chaleureux et terrien.
    dwarf = {
        swaps = {
            [10] = {
                oui = "ouais", non = "nan", bien = "ben", ami = "copain", amis = "copains",
                amie = "copine", amies = "copines", ["l'ami"] = "le copain",
                homme = "gars", ["l'homme"] = "le gars", enfant = "drôle", enfants = "drôles",
                ["l'enfant"] = "le drôle", petit = "p'tiot", petite = "p'tiote",
                ["très"] = "rudement", zut = "fouchtra", mince = "fouchtra",
                bonjour = "bien le bonjour",
            },
            [25] = {
                je = "che", suis = "chuis", moi = "mé", toi = "té", ["ça"] = "cha",
                si = "chi", sais = "chais", sait = "chait", ["s'il"] = "ch'il",
                ["voilà"] = "vlà", celui = "çui", avec = "avé", beaucoup = "un brave tas",
                vraiment = "pour de vrai", regarde = "r'garde", maintenant = "asteure",
                ["aujourd'hui"] = "anuit",
            },
            [45] = {
                argent = "magot", ["l'argent"] = "le magot", ["d'argent"] = "de magot",
                travail = "ouvrage", travailler = "trimer", manger = "casser la croûte",
                boire = "boire un coup", ["bière"] = "chopine", maison = "chaumière",
                froid = "fret", froide = "frette", droit = "dret", ["tête"] = "caboche",
                gens = "braves gens", dormir = "roupiller", enfin = "enfin bref",
            },
            [70] = {
                putain = "fouchtra de fouchtra", merde = "nom d'une pioche",
            },
        },
        patterns = {
            { "^c'", "ch'", 20 },                    -- ch'est, ch'était
            { "^s'", "ch'", 20 },                    -- ch'en, ch'il
            { "ss", "ch", 40 },                      -- pochible, auchi
            { "^s([aeiouy\195])", "ch%1", 55 },      -- chur, chans, chûr
            { "^c([ei])", "ch%1", 60 },              -- chette, chela
        },
        tails = { ", pardi.", ", fouchtra !", ", pour sûr.", " Allez, on boit un coup !",
                  ", nom d'une pioche." },
    },

    -- Troll : créole des Antilles. Pas de copule (i grand), mwen/ou/nou/zot,
    -- ké pour le futur, r final avalé (pou, jou), oi -> wa.
    troll = {
        swaps = {
            [10] = {
                moi = "mwen", je = "mwen", ["j'ai"] = "mwen", ["j'aime"] = "mwen enmé",
                tu = "ou", toi = "ou", ["t'es"] = "ou", vous = "zot", nous = "nou",
                il = "i", elle = "i", ils = "yo", elles = "yo", eux = "yo",
                oui = "wi", ami = "zanmi", amis = "zanmi", ["l'ami"] = "zanmi-la",
                enfant = "ti moun", enfants = "ti moun", ["l'enfant"] = "ti moun-la",
                petit = "ti", petite = "ti", ["ça"] = "sa", ["c'est"] = "sé",
            },
            [25] = {
                est = "", suis = "", es = "", sommes = "", ["êtes"] = "", sont = "",
                ne = "", ["n'est"] = "", pas = "pa", que = "ki", qui = "ki",
                ["qu'il"] = "ki i", vais = "ka alé", allons = "ké", pour = "pou",
                parce = "pa'ce", dans = "adan", avec = "épi", aussi = "osi",
                rien = "ayen", quoi = "kisa", pourquoi = "poukisa", comment = "kouman",
                beaucoup = "anpil", ["très"] = "tèlman", bien = "byen", vraiment = "vréman",
            },
            [45] = {
                homme = "nonm", ["l'homme"] = "nonm-la", femme = "fanm", maison = "kay",
                argent = "lajan", ["l'argent"] = "lajan", ["d'argent"] = "lajan",
                eau = "dlo", ["l'eau"] = "dlo", esprit = "lespri", ["l'esprit"] = "lespri",
                esprits = "zespri", chose = "bagay", choses = "bagay", gens = "moun",
                beau = "bel", belle = "bel", ["journée"] = "jounen",
                maintenant = "kounyéla", ["aujourd'hui"] = "jòdi-a", toujours = "toujou",
                encore = "ankò", ensemble = "ansanm", bonjour = "bonjou", merci = "mèsi",
            },
            [70] = {
                manger = "manjé", parler = "palé", voir = "wè", sais = "sav", sait = "sav",
                veux = "vlé", veut = "vlé", faire = "fè", fait = "fè", dire = "di",
                dit = "di", aime = "enmé", pense = "ka pansé", monde = "moun",
                ["était"] = "té",
            },
        },
        patterns = {
            { "er$", "é", 30 },                                      -- gagné, mangé
            { "oi", "wa", 40 },                                      -- twas, nwa
            { "r$", "", 50 },                                        -- jou, pa
            { "([aou])r([bcdfgklmnpqstvz])", "%1'%2", 60 },          -- fo'te, pa'ti
        },
        tails = { ", oui-da.", ", zanmi.", ", man di'w.", " An nou alé !", ", respé." },
    },

    -- Orc : français rugueux et cassé. Pas d'articles, "moi" pour "je",
    -- verbes à l'infinitif.
    orc = {
        swaps = {
            [10] = {
                bonjour = "lok'tar", salut = "lok'tar", oui = "zug zug", ok = "dabu",
                ["d'accord"] = "dabu", merci = "dabu", ami = "camarade",
                amis = "camarades", ["l'ami"] = "camarade", humain = "peau-rose",
                humains = "peaux-roses", ["l'humain"] = "peau-rose",
            },
            [30] = {
                je = "moi", ["j'ai"] = "moi avoir", tu = "toi", suis = "être", es = "être",
                ["t'es"] = "toi être", est = "être", ["c'est"] = "ça être",
                ["n'est"] = "être", sommes = "être", ["êtes"] = "être", sont = "être",
                ai = "avoir", as = "avoir", a = "avoir", avons = "avoir", ont = "avoir",
                vais = "aller", vas = "aller", va = "aller", allons = "aller",
                vont = "aller", veux = "vouloir", veut = "vouloir", peux = "pouvoir",
                peut = "pouvoir", fais = "faire", pense = "penser", sais = "savoir",
                sait = "savoir", ["était"] = "être", avait = "avoir", ne = "",
            },
            [45] = {
                le = "", la = "", les = "", un = "", une = "", des = "", du = "",
                ["très"] = "trop", beaucoup = "trop", vraiment = "",
            },
            [55] = {
                ennemi = "gibier", tuer = "écraser", tue = "écrase", combattre = "cogner",
                mourir = "crever", ["lâche"] = "mauviette", faible = "mauviette",
                fort = "costaud", bien = "bon", petit = "minus", guerrier = "grunt",
                guerriers = "grunts", maison = "tanière", gagner = "vaincre",
            },
        },
        patterns = {
            { "^l'", "", 20 },              -- l'Alliance -> Alliance
            { "^j'", "moi ", 25 },          -- j'aime -> moi aime
        },
        tails = { ", zug zug.", " Lok'tar ogar !", ", dabu.", " Pour la Horde !" },
    },

    -- Draenei : accent d'Europe de l'Est, doux et exotique (r roulés, u -> ou),
    -- vocabulaire soutenu, articles indéfinis avalés.
    draenei = {
        swaps = {
            [10] = {
                oui = "da", non = "niet", bonjour = "salutations", salut = "salutations",
                ami = "camarade", amis = "camarades", ["l'ami"] = "le camarade",
                merci = "spassiba",
            },
            [25] = {
                mais = "toutefois", beaucoup = "grandement",
                ["très"] = "fort", maintenant = "à présent", ["aujourd'hui"] = "en ce jour",
                ["ça"] = "cela", vraiment = "véritablement", pense = "crois",
                penser = "croire", regarde = "contemple",
                maison = "demeure", gens = "peuples", ["voilà"] = "voici",
                ["bientôt"] = "sous peu", vite = "prestement", ennemi = "adversaire",
                beau = "splendide", belle = "splendide", ["génial"] = "admirable",
                super = "admirable", souci = "tracas", partir = "prendre congé",
                ici = "en ce lieu", triste = "mélancolique", comprends = "saisis",
                comprendre = "saisir",
            },
            [45] = {
                un = "", une = "",
            },
        },
        patterns = {
            { "r+", "rr", 40 },                          -- pourrquoi, lumièrre
            { "^u", "ou", 60 },                          -- outile
            { "([^aeoqg\147])u", "%1ou", 60 },           -- tou, souis, plous
        },
        tails = { ", da.", ", camarade.", " Que la Lumière vous garde.",
                  ", ce n'est pas un problème.", ", naturellement." },
    },

    -- Gobelin : gouaille parisienne et argot de la rue, toujours pressé.
    goblin = {
        swaps = {
            [10] = {
                oui = "ouais", non = "nan", ami = "pote", amis = "potes", amie = "pote",
                ["l'ami"] = "le pote", argent = "pognon", ["l'argent"] = "le pognon",
                ["d'argent"] = "de pognon", homme = "mec", ["l'homme"] = "le mec",
                femme = "meuf", bonjour = "salut", salut = "yo",
            },
            [30] = {
                travail = "boulot", travailler = "bosser", travaille = "bosse",
                aime = "kiffe", aimer = "kiffer", ["j'aime"] = "je kiffe",
                adore = "kiffe grave", ["très"] = "grave", beaucoup = "un max",
                vraiment = "carrément", donc = "du coup", alors = "du coup",
                rien = "que dalle", enfant = "gamin", enfants = "gamins",
                ["l'enfant"] = "le gamin", maison = "baraque", manger = "bouffer",
                mange = "bouffe", nourriture = "bouffe", comprends = "piges",
                comprendre = "piger", regarde = "mate", regarder = "mater",
                ["voilà"] = "v'là", celui = "çui", cela = "ça",
            },
            [55] = {
                ["génial"] = "d'la balle", super = "d'la balle", ["énorme"] = "de ouf",
                fou = "ouf", folle = "ouf", bizarre = "chelou", vite = "fissa",
                nul = "naze", nulle = "naze", ennuyeux = "relou", ennuyeuse = "relou",
                chef = "boss", patron = "boss", gardes = "keufs", cher = "chéro",
                ["chère"] = "chéro", voler = "piquer", maintenant = "direct",
                dormir = "pioncer", ["bière"] = "mousse", boire = "picoler",
                parler = "tchatcher",
            },
        },
        patterns = {
            -- e muet avalé : p'tit, d'main, r'garder, s'maine, s'ra
            { "^([bcdfjlmnprstv])e([bcdfgjlmnpqrstvz][aeiouy\195])", "%1'%2", 40 },
        },
        tails = { " Tu piges ?", " Le temps, c'est de la thune !", ", grave.", ", hé hé.",
                  ", affaire conclue." },
    },

    -- Gilnéen : bourgeois du XIXe siècle, policé et vieille France.
    gilnean = {
        swaps = {
            [10] = {
                oui = "certes", non = "nenni", pas = "point", zut = "fichtre",
                mince = "diantre", putain = "sacrebleu", merde = "palsambleu",
                bonjour = "bien le bonjour", salut = "mes hommages", ok = "fort bien",
                ["d'accord"] = "soit", merci = "grand merci",
            },
            [25] = {
                ["très"] = "fort", beaucoup = "prodigieusement", vraiment = "assurément",
                maintenant = "à présent", ["aujourd'hui"] = "ce jourd'hui",
                ["ça"] = "cela", vite = "promptement", ["bientôt"] = "sous peu",
                souvent = "fréquemment", ici = "céans",
            },
            [45] = {
                argent = "numéraire", ["l'argent"] = "le numéraire",
                ["d'argent"] = "de numéraire", maison = "demeure", ["génial"] = "épatant",
                super = "épatant", cool = "épatant", bizarre = "singulier",
                nul = "médiocre", nulle = "médiocre", homme = "monsieur",
                ["l'homme"] = "le monsieur", hommes = "messieurs", femme = "dame",
                femmes = "dames", enfants = "marmots", ami = "cher ami",
                amie = "chère amie", travail = "labeur", manger = "se restaurer",
                boire = "trinquer", gens = "honnêtes gens", fou = "toqué",
                folle = "toquée", ["drôle"] = "cocasse",
            },
        },
        patterns = {},
        tails = { ", ma foi.", ", que diable !", " Fichtre !", ", ne vous déplaise.",
                  ", à n'en point douter." },
    },

    -- Kul Tiran : côte bretonne et normande, parler de marin (dame !, asteure,
    -- biau, mei/tei) et vocabulaire de bord.
    kultiran = {
        swaps = {
            [10] = {
                oui = "dame oui", non = "dame non", bonjour = "ohé", salut = "ohé",
                ami = "matelot", amis = "matelots", ["l'équipe"] = "l'équipage",
                groupe = "équipage", chef = "pacha", capitaine = "pacha",
                patron = "pacha", adieu = "bon vent",
            },
            [30] = {
                ["très"] = "ben", beaucoup = "un paquet", maintenant = "asteure",
                ["aujourd'hui"] = "anhui", ["bientôt"] = "tantôt", ["voilà"] = "v'là",
                quoi = "quoi donc", gauche = "bâbord", droite = "tribord",
                cuisine = "coquerie", lit = "hamac", toilettes = "poulaines",
                sol = "pont", chambre = "cabine", bateau = "rafiot",
            },
            [50] = {
                perdu = "à la dérive", perdue = "à la dérive",
                ["fatigué"] = "sur les rotules", ["fatiguée"] = "sur les rotules",
                argent = "pécule", ["l'argent"] = "le pécule", ["d'argent"] = "de pécule",
                enfant = "mousse", enfants = "mousses", ["l'enfant"] = "le mousse",
                idiot = "marin d'eau douce", ["imbécile"] = "marin d'eau douce",
                nourriture = "mangeaille", manger = "becqueter",
                boire = "boire une bolée", ["tempête"] = "tourmente",
                partir = "larguer les amarres",
            },
        },
        patterns = {
            { "eau", "iau", 40 },           -- biau, batiau, nouviau
            { "oi$", "ei", 50 },            -- mei, tei, pourquei
            { "oi([^n])", "ei%1", 50 },     -- treis, veir, seir
        },
        tails = { ", dame !", " Par les marées !", " Bon vent !", ", tonnerre de Brest !",
                  ", et vogue la galère." },
    },

    -- Vrykul : français archaïque et épique (icelui, moult, occire, oncques),
    -- graphie ancienne (estre, forest, j'estois).
    vrykul = {
        swaps = {
            [10] = {
                oui = "oïl", non = "nej", bonjour = "salut et honneur",
                salut = "salut et honneur", merci = "skål", tuer = "occire",
                tue = "occit", ["tué"] = "occis", ["tués"] = "occis", beaucoup = "moult",
                ["très"] = "moult", maintenant = "ores", jamais = "oncques",
                celui = "icelui", celle = "icelle", ceux = "iceux", celles = "icelles",
            },
            [30] = {
                mourir = "tomber au combat", meurt = "tombe au combat",
                boire = "boire l'hydromel", ["bière"] = "cervoise",
                boisson = "cervoise", combattre = "guerroyer", fort = "puissant",
                forte = "puissante", courageux = "vaillant", courageuse = "vaillante",
                avec = "avecque", vraiment = "en vérité", ["aujourd'hui"] = "en ce jour",
                ici = "en ces lieux", ["bientôt"] = "tantôt",
            },
            [55] = {
                ["épée"] = "lame", chef = "jarl", maison = "halle", homme = "mortel",
                hommes = "mortels", gens = "mortels", enfant = "rejeton",
                ennemi = "adversaire", ennemis = "adversaires", amis = "compagnons",
                gloire = "gloire éternelle",
                vais = "vais",              -- sinon "([vtr])ais$" en ferait "vois"
            },
        },
        patterns = {
            { "ê", "es", 40 },                                  -- estre, forest, teste
            { "â", "as", 45 },                                  -- chasteau, asme
            { "ô", "os", 45 },                                  -- bientost, coste
            { "î", "is", 45 },                                  -- maistre, isle
            { "^é([tcp])", "es%1", 55 },                        -- estoile, escole, espée
            { "^([cdjlmnst]')é([tcp])", "%1es%2", 55 },         -- l'esté, d'escole
            { "([vtr])ait$", "%1oit", 65 },                     -- avoit, estoit
            { "([vtr])ais$", "%1ois", 65 },                     -- j'estois, serois
            { "([vtr])aient$", "%1oient", 65 },                 -- estoient
        },
        tails = { ", par les ancêtres !", " Skål !", ", ainsi soit-il.",
                  " Que les sagas s'en souviennent !", " Pour Odyn !" },
    },

    -- Pirate : flibustier à la française (mille sabords, j'vas, vot' butin).
    pirate = {
        swaps = {
            [10] = {
                oui = "ouais", bonjour = "ohé du bateau", salut = "ohé du bateau",
                amis = "forbans", argent = "butin", ["l'argent"] = "le butin",
                ["d'argent"] = "de butin", ["pièces"] = "doublons",
                capitaine = "cap'taine", chef = "cap'taine", vais = "vas",
            },
            [25] = {
                ["très"] = "sacrément", vraiment = "diablement", beaucoup = "tout plein",
                groupe = "équipage", ["l'équipe"] = "l'équipage", bateau = "vaisseau",
                ennemi = "ruffian", ennemis = "ruffians",
                ["l'ennemi"] = "le ruffian", attaquer = "aborder", attaquons = "abordons",
                regarde = "vise", regardez = "visez", parler = "causer",
                tuer = "trucider", tue = "trucide", voleur = "forban", voleurs = "forbans",
                enfant = "moussaillon", enfants = "moussaillons",
                ["l'enfant"] = "le moussaillon",
            },
            [55] = {
                mince = "mille sabords", zut = "mille sabords",
                putain = "par tous les diables", merde = "mille millions de mille sabords",
                idiot = "bachi-bouzouk", ["imbécile"] = "moule à gaufres",
                mourir = "nourrir les poissons", fou = "toqué", folle = "toquée",
                boire = "écluser", nourriture = "tambouille",
            },
        },
        patterns = {
            -- finale populaire avalée : vot', not', êt', possib'
            { "([bcdfgptv])([rl])e$", "%1'", 50 },
        },
        tails = { ", mille sabords !", " À l'abordage !", ", par tous les diables !",
                  " Yo-ho-ho !", ", et une bouteille de rhum !" },
    },

    -- Légende vivante : rien que des chutes, en argot des jeunes et des streams.
    legend = {
        tails = {
            "Validé.",
            "Le GOAT.",
            "Je gère, non ?",
            "Sans mentir.",
            "Big brain.",
            "Laissez-moi cuisiner.",
            "Du premier coup.",
            "Ez.",
            "GG.",
            "Gros W.",
            "Banger certifié.",
            "Toujours dans le game.",
            "Carton plein.",
            "De rien.",
            "C'était voulu.",
            "Faites-moi confiance, je suis une légende.",
            "Chat, c'était stylé ?",
            "Trop stylé.",
            "De ouf.",
            "Ça passe crème.",
            ", évidemment.",
            ", tranquille.",
            ", sans mentir.",
            "*fait le flex*",
            "*hoche la tête avec sagesse*",
        },
    },
}

for id, def in pairs(FRENCH) do Accent.AddLocale("frFR", id, def) end
