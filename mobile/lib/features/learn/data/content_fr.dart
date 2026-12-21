import 'learn_models.dart';

const learnFr = <LearnTopic>[
  LearnTopic(
    id: LearnIds.pillars,
    title: 'Les 5 piliers de l\'islam',
    subtitle: 'Les bases que tout musulman pratique',
    intro: 'L\'islam repose sur cinq piliers, cités par le Prophète ﷺ dans un hadith célèbre '
        '(rapporté par Al-Bukhârî et Muslim).',
    sections: <LearnSection>[
      LearnSection('Les cinq piliers', <LearnStep>[
        LearnStep('La Shahâda, l\'attestation de foi',
            'Ash-hadu an lâ ilâha illa-llâh, wa ash-hadu anna Muhammadan rasûlu-llâh : « J\'atteste qu\'il '
                'n\'y a de divinité qu\'Allah et que Muhammad est Son messager. »',
            arabic: Formula.shahada),
        LearnStep('La prière (Salât)',
            'Cinq prières par jour, à leur heure : Subh, Dhuhr (Tisbaar), Asr (Takkusaan), Maghrib (Timis) et Icha (Gée).',
            action: LearnAction.times),
        LearnStep('L\'aumône (Zakât)',
            'Chaque année, donner 2,5 % de l\'épargne qui a atteint le seuil (nisâb) depuis un an, aux personnes qui y ont droit.'),
        LearnStep('Le jeûne du Ramadan (Sawm)',
            'Pendant le mois de Ramadan, ne pas manger, boire ni avoir de rapports de l\'aube au coucher du soleil.'),
        LearnStep('Le pèlerinage (Hajj)',
            'Aller à La Mecque une fois dans sa vie, si l\'on en a les moyens physiques et financiers.'),
      ]),
    ],
  ),
  LearnTopic(
    id: LearnIds.faith,
    title: 'Les 6 piliers de la foi',
    subtitle: 'Ce en quoi le croyant a foi (Imân)',
    intro: 'La foi, c\'est croire de tout son cœur en six choses, enseignées dans le hadith de Jibrîl (rapporté par Muslim).',
    sections: <LearnSection>[
      LearnSection('Croire en…', <LearnStep>[
        LearnStep('Allah', 'Le Dieu unique, sans associé, Créateur de toute chose.'),
        LearnStep('Ses anges', 'Créés de lumière, ils obéissent à Allah, comme Jibrîl (Gabriel).'),
        LearnStep('Ses livres', 'La Torah, les Psaumes, l\'Évangile et le Coran, le dernier, révélé à Muhammad ﷺ.'),
        LearnStep('Ses messagers', 'D\'Adam à Muhammad ﷺ, le sceau des prophètes, en passant par Nûh, Ibrâhîm, Mûsâ et \'Îsâ.'),
        LearnStep('Le Jour dernier', 'La résurrection, le jugement, le Paradis et l\'Enfer.'),
        LearnStep('Le destin (Qadar)', 'Tout ce qui arrive, bien ou mal, se produit par la volonté et la connaissance d\'Allah.'),
      ]),
    ],
  ),
  LearnTopic(
    id: LearnIds.wudu,
    title: 'Les ablutions',
    subtitle: 'Se purifier avant la prière, geste par geste',
    intro: 'On fait les ablutions (woudou, « jàpp ») avec de l\'eau propre avant de prier, quand on n\'est plus en état de pureté. '
        'Comptez deux à trois minutes.',
    sections: <LearnSection>[
      LearnSection('Pas à pas', <LearnStep>[
        LearnStep('L\'intention', 'Dans son cœur, vouloir se purifier pour la prière. Dire « Bismillâh ».', arabic: Formula.bismillah),
        LearnStep('Les mains', 'Laver les mains jusqu\'aux poignets, 3 fois.'),
        LearnStep('La bouche', 'Se rincer la bouche, 3 fois.'),
        LearnStep('Le nez', 'Aspirer un peu d\'eau par le nez puis la rejeter, 3 fois.'),
        LearnStep('Le visage', 'Laver tout le visage, du haut du front au menton et d\'une oreille à l\'autre, 3 fois.'),
        LearnStep('Les bras', 'Laver le bras droit, coude compris, puis le gauche, 3 fois chacun.'),
        LearnStep('La tête', 'Passer les mains mouillées sur la tête, du front à la nuque puis retour, 1 fois.'),
        LearnStep('Les oreilles', 'Avec de l\'eau nouvelle, essuyer l\'intérieur et l\'arrière des oreilles, 1 fois.'),
        LearnStep('Les pieds', 'Laver le pied droit, cheville comprise, puis le gauche, 3 fois chacun, en passant entre les orteils.'),
      ]),
      LearnSection('Ce qui annule les ablutions', <LearnStep>[
        LearnStep('Aller aux toilettes', 'Urine, selles ou gaz.'),
        LearnStep('Le sommeil profond', 'Ou perdre connaissance.'),
        LearnStep('Le toucher avec désir', 'Ou toucher ses parties intimes avec la main.'),
      ], numbered: false),
    ],
    note: 'Après les rapports conjugaux ou la fin des règles, il faut le grand lavage (ghusl). Sans eau, on peut faire '
        'le tayammum avec de la terre propre.',
  ),
  LearnTopic(
    id: LearnIds.salat,
    title: 'Comment prier',
    subtitle: 'Une prière de 2 rak\'as, geste par geste',
    intro: 'Avant de prier : être en état d\'ablution, avoir le corps, les vêtements et le lieu propres, être couvert '
        'et se tourner vers la Qibla (La Mecque).',
    sections: <LearnSection>[
      LearnSection('Une rak\'a', <LearnStep>[
        LearnStep('Commencer', 'Debout, avoir l\'intention de la prière, lever les mains et dire « Allâhu akbar ».',
            arabic: Formula.takbir),
        LearnStep('Réciter', 'Réciter Al-Fâtiha, puis une sourate courte (dans les deux premières rak\'as).',
            action: LearnAction.fatiha),
        LearnStep('S\'incliner (Rukû\')', 'Dire « Allâhu akbar », s\'incliner, mains sur les genoux, dos droit, et dire '
            '« Subhâna rabbiya-l-\'azîm ».', arabic: Formula.ruku),
        LearnStep('Se relever', 'Dire « Sami\'a-llâhu li-man hamidah », puis debout « Rabbanâ wa laka-l-hamd ».',
            arabic: Formula.rise),
        LearnStep('Se prosterner (Sujûd)', 'Dire « Allâhu akbar » et poser au sol le front, le nez, les mains, les genoux '
            'et les orteils. Dire « Subhâna rabbiya-l-a\'lâ ».', arabic: Formula.sujud),
        LearnStep('S\'asseoir', 'Se redresser assis un court moment en disant « Allâhu akbar ».'),
        LearnStep('Se prosterner encore', 'Faire une deuxième prosternation, comme la première. La rak\'a est finie.'),
      ]),
      LearnSection('Terminer la prière', <LearnStep>[
        LearnStep('Le Tashahhud', 'Après la 2e rak\'a, rester assis et réciter le tashahhud (« At-tahiyyâtu lillâh… »). '
            'Pour une prière de 3 ou 4 rak\'as, se relever ensuite et continuer.', action: LearnAction.duas),
        LearnStep('Le salut (Taslîm)', 'À la fin, assis, dire « As-salâmu \'alaykum » en tournant la tête vers la droite, puis vers la gauche.',
            arabic: Formula.salam),
      ]),
      LearnSection('Les cinq prières', <LearnStep>[
        LearnStep('Subh (Fajr)', '2 rak\'as, à voix haute.'),
        LearnStep('Dhuhr · Tisbaar', '4 rak\'as, à voix basse.'),
        LearnStep('Asr · Takkusaan', '4 rak\'as, à voix basse.'),
        LearnStep('Maghrib · Timis', '3 rak\'as, les deux premières à voix haute.'),
        LearnStep('Icha · Gée', '4 rak\'as, les deux premières à voix haute.'),
      ], numbered: false),
    ],
    note: 'Au Sénégal on suit surtout l\'école malikite : beaucoup prient les bras le long du corps. Pour apprendre le '
        'tashahhud par cœur, rapprochez-vous d\'un imam ou d\'un oustaz.',
  ),
  LearnTopic(
    id: LearnIds.duas,
    title: 'Les invocations de la prière',
    subtitle: 'Le tashahhud, la prière sur le Prophète ﷺ et les dhikr',
    intro: 'Ce qu\'on dit assis à la fin de la prière, puis juste après. Le texte arabe, sa lecture en lettres latines '
        'et son sens. Répétez-les doucement jusqu\'à les savoir par cœur.',
    sections: <LearnSection>[
      LearnSection('Assis, avant le salut', <LearnStep>[
        LearnStep('Le tashahhud', 'At-tahiyyâtu lillâh, az-zâkiyâtu lillâh, at-tayyibâtu-s-salawâtu lillâh. As-salâmu \'alayka ayyuha-n-nabiyyu wa rahmatu-llâhi wa barakâtuh. As-salâmu \'alaynâ wa \'alâ \'ibâdi-llâhi-s-sâlihîn. Ash-hadu an lâ ilâha illa-llâhu wahdahu lâ sharîka lah, wa ash-hadu anna Muhammadan \'abduhu wa rasûluh. Sens : les salutations, les bonnes œuvres et les prières sont à Allah. Paix sur toi, '
            'ô Prophète… Je témoigne qu\'il n\'y a de dieu qu\'Allah et que Muhammad est Son serviteur et Son messager.',
            arabic: Formula.tashahhud),
        LearnStep('La prière sur le Prophète ﷺ', 'Au dernier tashahhud seulement. Allâhumma salli \'alâ Muhammadin wa \'alâ âli Muhammad, kamâ sallayta \'alâ Ibrâhîma wa \'alâ âli Ibrâhîm, wa bârik \'alâ Muhammadin wa \'alâ âli Muhammad, kamâ bârakta \'alâ Ibrâhîma wa \'alâ âli Ibrâhîm, fi-l-\'âlamîna innaka hamîdun majîd.', arabic: Formula.salawat),
        LearnStep('Une invocation', 'Avant le salut, on peut demander protection : Allâhumma innî a\'ûdhu bika min \'adhâbi jahannam, wa min \'adhâbi-l-qabr, wa min fitnati-l-mahyâ wa-l-mamât, wa min sharri fitnati-l-masîhi-d-dajjâl.', arabic: Formula.refuge),
        LearnStep('Le salut', 'Dire « As-salâmu \'alaykum » en tournant la tête à droite, puis à gauche.',
            arabic: Formula.salam),
      ]),
      LearnSection('Après la prière', <LearnStep>[
        LearnStep('Demander pardon', '« Astaghfiru-llâh », 3 fois.', arabic: Formula.istighfar),
        LearnStep('Subhâna-llâh', '33 fois : gloire à Allah.', arabic: Formula.subhanallah),
        LearnStep('Al-hamdu li-llâh', '33 fois : louange à Allah.', arabic: Formula.alhamdulillah),
        LearnStep('Allâhu akbar', '33 fois : Allah est le plus grand.', arabic: Formula.takbir),
      ], numbered: false),
    ],
    note: 'Faites vérifier votre récitation par un imam ou un oustaz : il corrigera la prononciation.',
  ),
  LearnTopic(
    id: LearnIds.farata,
    title: 'Farata et sunna',
    subtitle: 'Ce qui est obligatoire, ce qui est recommandé',
    intro: 'Un farata (fard) est obligatoire : s\'il manque, l\'acte n\'est pas valable. Une sunna est un acte du Prophète ﷺ '
        'fortement recommandé. Repères de l\'école malikite (Al-Akhdarî).',
    sections: <LearnSection>[
      LearnSection('Farata des ablutions (7)', <LearnStep>[
        LearnStep('L\'intention', 'Au moment de laver le visage.'),
        LearnStep('Laver le visage', ''),
        LearnStep('Laver les bras', 'Jusqu\'aux coudes compris.'),
        LearnStep('Essuyer toute la tête', ''),
        LearnStep('Laver les pieds', 'Jusqu\'aux chevilles comprises.'),
        LearnStep('Frotter (dalk)', 'Passer la main sur chaque partie lavée.'),
        LearnStep('Enchaîner sans pause (fawr)', 'Ne pas laisser sécher une partie avant la suivante.'),
      ]),
      LearnSection('Sunna des ablutions', <LearnStep>[
        LearnStep('Laver les mains au début', ''),
        LearnStep('Rincer la bouche, aspirer et rejeter l\'eau du nez', ''),
        LearnStep('Revenir en essuyant la tête', 'De la nuque vers le front.'),
        LearnStep('Essuyer les oreilles avec de l\'eau nouvelle', ''),
        LearnStep('Respecter l\'ordre des farata', ''),
      ], numbered: false),
      LearnSection('Farata de la prière', <LearnStep>[
        LearnStep('L\'intention et le premier « Allâhu akbar »', 'Debout.'),
        LearnStep('Réciter Al-Fâtiha', 'Debout, dans chaque rak\'a.'),
        LearnStep('L\'inclinaison et le redressement', ''),
        LearnStep('Les prosternations et l\'assise entre elles', ''),
        LearnStep('Le salut final', 'Assis.'),
        LearnStep('Le calme (tuma\'nîna)', 'Rester immobile un instant dans chaque position.'),
        LearnStep('Le bon ordre', 'Faire chaque geste à sa place.'),
      ]),
      LearnSection('Sunna de la prière', <LearnStep>[
        LearnStep('Réciter une sourate après Al-Fâtiha', 'Dans les deux premières rak\'as.'),
        LearnStep('Voix haute ou basse', 'Selon la prière.'),
        LearnStep('Les autres « Allâhu akbar »', 'Et « Sami\'a-llâhu li-man hamidah ».'),
        LearnStep('Les deux tashahhud et leurs assises', ''),
      ], numbered: false),
    ],
    note: 'Oublier une sunna importante se répare par les prosternations de l\'oubli (sujûd as-sahw). Demandez à votre imam.',
  ),
  LearnTopic(
    id: LearnIds.makkah,
    title: 'Guide de La Mecque',
    subtitle: 'Préparer le voyage, puis l\'Omra et le Hajj',
    intro: 'Le Hajj a lieu chaque année du 8 au 13 Dhûl-Hijja. L\'Omra peut se faire toute l\'année. Partez avec une agence '
        'agréée et suivez son guide sur place.',
    sections: <LearnSection>[
      LearnSection('Avant de partir', <LearnStep>[
        LearnStep('L\'intention', 'Partir pour Allah, avec de l\'argent licite, après avoir réglé ses dettes et demandé pardon.'),
        LearnStep('Les papiers', 'Passeport valable plus de 6 mois et visa Hajj ou Omra, obtenu par une agence agréée.'),
        LearnStep('La santé', 'Vaccin contre la méningite (obligatoire), bilan médical, vos médicaments et leur ordonnance.'),
        LearnStep('Les bagages', 'Pour les hommes, deux pièces de tissu blanc (ihrâm). Sandales, petit sac, gourde.'),
        LearnStep('Apprendre les rites', 'Lire ce guide, suivre les cours de votre agence ou de votre mosquée.'),
      ]),
      LearnSection('L\'Omra, sur place', <LearnStep>[
        LearnStep('L\'ihrâm au mîqât', 'Se laver, mettre les habits d\'ihrâm, formuler l\'intention et dire la talbiya '
            '« Labbayka-llâhumma labbayk ».', arabic: Formula.talbiya),
        LearnStep('Le tawâf', 'Faire 7 tours autour de la Kaaba, en partant de la Pierre noire, la Kaaba à votre gauche.'),
        LearnStep('Deux rak\'as', 'Prier deux rak\'as derrière le Maqâm Ibrâhîm si possible, puis boire l\'eau de Zamzam.'),
        LearnStep('Le sa\'y', 'Faire 7 trajets entre Safâ et Marwa, en commençant par Safâ.'),
        LearnStep('Couper les cheveux', 'Les hommes se rasent ou raccourcissent, les femmes coupent une mèche. L\'Omra est finie.'),
      ]),
      LearnSection('Les jours du Hajj', <LearnStep>[
        LearnStep('8 Dhûl-Hijja · Minâ', 'En ihrâm, se rendre à Minâ et y prier.'),
        LearnStep('9 · Arafat', 'Le grand jour : rester à Arafat jusqu\'au coucher du soleil, en invocations. Puis passer la nuit à Muzdalifa.'),
        LearnStep('10 · L\'Aïd', 'Lancer 7 cailloux à la grande stèle, sacrifier, se raser, puis faire le tawâf al-ifâda et le sa\'y.'),
        LearnStep('11 au 13 · Minâ', 'Chaque jour, lancer 7 cailloux à chacune des trois stèles.'),
        LearnStep('Avant de partir', 'Le tawâf d\'adieu (al-wadâ\') autour de la Kaaba.'),
      ]),
    ],
    note: 'Beaucoup de pèlerins visitent aussi la mosquée du Prophète ﷺ à Médine : c\'est recommandé, mais ce n\'est pas un rite du Hajj.',
  ),
];
