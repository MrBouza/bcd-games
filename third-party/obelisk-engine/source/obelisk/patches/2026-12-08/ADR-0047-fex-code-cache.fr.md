# ADR-0047 — Cache de code FEX sur disque (DiskCache) pour Wine Linux sur iOS

Statut : Proposé le 8 décembre 2026 (code prêt, pas encore compilé ni essayé sur iPhone).
Références : ADR-0009 (tranches), ADR-0024/0025 (recompilation), ADR-0030 (SMC), ADR-0044 (FEXCore `2a17283`).

## Contexte

- Objectif de Twenty (8/12) : chargement de Rocket League plus court (62–70 s jusqu'au menu sur le 18 Pro Max, Reset
  Linux prefix compris) et FPS plus stables (90–121 hors ligne au menu ; viser 60 fixes en écran externe, 120 au mieux).
- Le 23/11, `LoadScriptPackages` prenait 127 s sur 163 s de démarrage : la traduction x86 → ARM64 est refaite à chaque
  lancement, et chaque scène neuve en jeu en déclenche (saccades).
- FEX 2609 a ajouté un cache de code sur disque (`DiskCache`, base FOZ de Mesa, option `DISKCACHE`, défaut off ;
  https://fex-emu.com/FEX-2609/). Le FEX de Zagrios `2a17283` (notre moteur depuis l'ADR-0044) le contient déjà, avec
  `DiskCacheFileMapping`, `DiskCacheValidation`, `DiskCacheAnonCaching`, élagage des vieilles entrées.
- fexdarwin renvoie `nullopt` pour `LookupExecutableFileSection` : seul le mode « anonyme » marche (clé = hachage
  XXH3 des octets x86 du bloc + empreinte des pages), sans travail dans le frontal.
- Le portage iOS de `LoadCachedCode` (écriture par l'alias RW, `PublishCode`) est déjà dans `fex-ios-2a17283.patch`.

## Ce qui empêchait de l'allumer

1. **Adresse gravée** : `GuestSlots.h` (ADR-0009) émettait `GuestSlotPoolBase` (base de la réserve de 32 Gio) en
   constante dans `EmitRevLookup` (chemins rapides REP et pas des éléments vectoriels). La réserve change d'adresse
   d'un lancement à l'autre : un bloc repris du cache aurait lu une mauvaise table inverse.
2. **Rôle par contexte** : MULTIBLOCK et la vérification SMC se décident à l'exécution pour le seul contexte de
   RocketLeague.exe (`OBH_MULTIBLOCK_GAME_ONLY`, `OBH_SMC_GAME_NONE`), hors de la configuration hachée par FEX. Un bloc
   compilé sans vérification SMC dans le jeu aurait pu être repris par wineserver ou le lanceur EAC pour les mêmes
   octets.
3. **Espace d'adressage** : `DiskCacheFileMapping` mappe 8 Gio par fichier ouvert, et par contexte FEX en
   mono-processus.
4. fexdarwin ne lit pas les variables `FEX_*` ; Engine.cpp ne passait qu'une seule option `--fex-config`.

## Choix

- `voile-patches/2026-12-08/fex-ios-diskcache-2a17283.patch` (à appliquer après `fex-ios-2a17283.patch`) :
  - nouveau champ `JITPointers::GuestSlotPoolBase` ; `EmitRevLookup`/`EmitWalkCheck` le lisent par `ldr [x28, #off]`
    au lieu de 2 à 4 `movz/movk` ; posé à la création du cœur JIT et au début de chaque `CompileBlock` (même thread,
    même espace que la constante d'avant, y compris pour un bloc pris dans le cache) ;
  - clé du cache : bits 4 (MULTIBLOCK effectif) et 5 (SMC retirée) dans `MakeLookupKey` ; mode tranches, `Shift`,
    `RevBits` (immédiats) et taille de fenêtre ajoutés à la configuration hachée dans `DiskCache::Init`.
- Engine.cpp : `OBH_FEX_CONFIG` accepte plusieurs options séparées par `;`, placées après `MULTIBLOCK=0`.
- Madeira (Réglages › Runtimes › Wine Linux) : « FEX code cache » Off / Check / On, défaut Off. On =
  `DISKCACHE=1;DISKCACHEPATH=<Library/Caches/ObeliskLinux/fex-diskcache/>;DISKCACHEFILEMAPPING=0` ; Check ajoute
  `DISKCACHEVALIDATION=1` (FEX traduit quand même et compare au cache, écarts dans le journal moteur). Bouton pour
  vider le cache. Patch : `voile-patches/2026-12-08/madeira-0.2.183-cache-profilage.patch`.
- Même patch Madeira : interrupteur « Engine profiling » qui ne force plus `OBH_PROFILE` et `LKD_FS_STATS` à off
  (échantillonneur 10 ms par thread hôte, fichier `.profil` à côté du journal moteur, symbolisation par `atos`).

## Correctif du 8 décembre (essai iPhone 1)

- 0.2.184 sur le 18 Pro Max : cache On et Check, le moteur meurt sur le premier bloc (`sh`, ld-linux) : faute
  SIGSEGV dans `DiskCache::Lookup` → `memmove` à l'adresse invitée brute `0x7ffff7fe02c0`. Le cache amont lit les
  octets x86 à l'adresse invitée (`reinterpret_cast<const uint8_t*>(GuestRIP)`), valable seulement si invité = hôte ;
  chez nous l'invité passe par la table de tranches. Cache Off : session normale (164 s, ~60 images/s).
- Correctif : `DiskCache::ReadGuestCode` copie les octets comme le décodeur les lit (G2H, vues des pages gardées),
  utilisé pour le hachage anonyme, l'empreinte, la validation et le rangement (`Core.cpp`) ; les relocalisations
  `PatchableData`/`CRC` du chargement lisent aussi par G2H (`CodeCache.cpp`).
- Les blocs dont une page demande la vérification SMC au moment de la compilation (`NeedsCodeValidation`, mtrack) ne
  sont ni repris ni rangés : cet état n'est pas dans la clé.

## Règles du projet

- Invisible pour le jeu : le cache ne contient que du code ARM64 de l'émulateur, dans le conteneur de l'app, hors de
  la mémoire invitée. Aucune DLL Windows ni EAC n'est modifiée ou lue autrement que par la traduction normale.
- Patch privé, non proposé à FEX (règle anti-IA de FEX).

## Validation prévue (iPhone 18 Pro Max)

1. Cache Off, profilage On : référence (temps jusqu'au menu, CSV de métriques, `.profil`).
2. Cache Check, deux lancements : le second doit donner 0 écart de validation dans le journal.
3. Cache On, deux lancements, même scène : temps jusqu'au menu, images > 33 ms en Free Play, taille du cache.
4. Une partie en ligne (compte secondaire conseillé) pour vérifier qu'EAC ne voit aucune différence.

## Risques

- Bloc repris alors que la traduction dépendrait d'un autre état non haché : c'est ce que Check détecte.
- Taille : plafond FEX 1 Gio par fichier (`DISKCACHEMAXFILESIZE`), dans Library/Caches (iOS peut le purger).
- `ldr` de la base de réserve : une lecture L1 au lieu d'une constante ; coût à mesurer, attendu négligeable.
