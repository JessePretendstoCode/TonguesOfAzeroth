-- Hidden words for the Language Trainer when Glyphic speaks French. Written
-- with their accents: the trainer compares letters without them, and a
-- word's length is counted that way ("forêt" is five, "cœur" is five).
-- Nouns of the world the game lives in, no hyphens or apostrophes.
local _, ns = ...
if not (ns.Trainer and ns.Trainer.AddWords) then return end

ns.Trainer.AddWords("frFR", {
    [4] = {
        "ange", "aile", "amie", "arme", "avis", "bain", "banc", "bête", "bleu", "bois",
        "bord", "bout", "brin", "café", "camp", "cape", "cerf", "chat", "chef", "ciel",
        "cire", "clef", "clou", "code", "coin", "cour", "cube", "dame", "dent", "dieu",
        "dune", "écho", "épée", "faim", "fête", "feux", "film", "fils", "foin", "fort",
        "four", "gant", "gare", "glas", "gong", "goût", "gris", "haie", "haut", "hier",
        "idée", "jade", "joie", "joue", "jour", "jupe", "lait", "lame", "lien", "lieu",
        "lion", "loin", "loup", "lune", "mage", "main", "mare", "mâle", "mère", "miel",
        "mine", "mode", "mois", "mort", "mule", "nain", "neuf", "nord", "note", "nuit",
        "ogre", "onde", "orge", "ours", "page", "pain", "paix", "pays", "peau", "pied",
        "pion", "pont", "port", "quai", "rame", "rang", "rêve", "rire", "rive", "robe",
        "rose", "roue", "rune", "sage", "saut", "soie", "soif", "soin", "soir", "sort",
        "tour", "toit", "tige", "trou", "tube", "vent", "vers", "vert", "veau", "vide",
        "voie", "voix", "yeux", "zinc",
    },
    [5] = {
        "arbre", "autel", "armée", "aigle", "ancre", "astre", "balle", "barbe", "barde", "baron",
        "bière", "blanc", "botte", "brume", "cadre", "calme", "canon", "carte", "champ", "chant",
        "chien", "chose", "cidre", "clerc", "cœur", "corde", "corne", "crâne", "crabe", "dague",
        "danse", "dette", "doigt", "drame", "écume", "éclat", "épice", "étain", "fable", "faute",
        "femme", "ferme", "fiole", "fleur", "flûte", "forêt", "forge", "fosse", "foule", "fruit",
        "garde", "givre", "glace", "goule", "grain", "guide", "herbe", "hiver", "hydre", "image",
        "jambe", "jaune", "joyau", "juste", "lance", "larme", "livre", "loyal", "lueur", "magie",
        "marée", "masse", "melon", "monde", "moine", "neige", "noble", "nuage", "océan", "ombre",
        "orage", "orque", "outil", "paume", "perle", "peste", "piège", "pique", "plage", "plume",
        "poème", "poing", "porte", "quête", "rayon", "reine", "ronce", "roche", "ruine", "sabre",
        "sable", "sauge", "scène", "selle", "signe", "socle", "soupe", "sabot", "tente", "terre",
        "titan", "tombe", "totem", "trêve", "tribu", "troll", "valse", "vague", "verre", "vigne",
        "ville", "voile",
    },
    [6] = {
        "abysse", "animal", "argent", "armure", "bateau", "blason", "bougie", "cabane", "cadeau", "calice",
        "cendre", "chaîne", "chemin", "cheval", "cierge", "cloche", "comète", "couple", "danger", "désert",
        "destin", "dragon", "druide", "éclair", "écorce", "écuyer", "église", "empire", "encens", "enfant",
        "esprit", "étoile", "faucon", "festin", "flamme", "flèche", "fleuve", "gibier", "glaive", "gloire",
        "grotte", "guerre", "hameau", "jardin", "jungle", "légion", "lièvre", "maison", "marais", "marché",
        "métier", "miroir", "moulin", "mousse", "navire", "oiseau", "palais", "parole", "pierre", "pirate",
        "poison", "potion", "prêtre", "prince", "prison", "racine", "refuge", "rivage", "rocher", "saphir",
        "secret", "soleil", "statue", "temple", "torche", "trésor", "vallée", "voyage", "zéphyr", "anneau",
        "volcan", "donjon", "élixir", "énigme", "oracle", "phénix",
    },
    [7] = {
        "ancêtre", "auberge", "bonheur", "brasier", "caverne", "chapeau", "château", "chimère", "colline", "corbeau",
        "couteau", "cristal", "écharpe", "falaise", "fantôme", "fortune", "gardien", "gobelin", "horizon", "justice",
        "lavande", "légende", "licorne", "lumière", "mémoire", "mystère", "murmure", "paysage", "pèlerin", "présage",
        "rempart", "rivière", "royaume", "sauvage", "sentier", "serment", "serpent", "sorcier", "taverne", "tempête",
        "tonneau", "tornade", "vampire", "village", "brigand", "cascade", "chanson", "colosse", "glacier", "goéland",
        "griffon", "matelot", "pelouse", "poterie", "prairie", "sagesse", "silence", "tambour", "trident", "tunique",
        "verglas", "honneur", "trophée",
    },
})
