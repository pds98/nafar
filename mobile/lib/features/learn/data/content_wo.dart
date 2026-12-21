import 'learn_models.dart';

// Wolof draft, to be reviewed in use (see nafar/i18n/relecture-wolof.xlsx).
const learnWo = <LearnTopic>[
  LearnTopic(
    id: LearnIds.pillars,
    title: 'Juróomi kenu lislaam',
    subtitle: 'Li jullit bu nekk war a def',
    intro: 'Lislaam dafa taxaw ci juróomi kenu, yi Yonent bi ﷺ lim ci benn hadiis bu siiw (Al-Bukhârî ak Muslim).',
    sections: <LearnSection>[
      LearnSection('Juróomi kenu yi', <LearnStep>[
        LearnStep('Seede (Shahâda)',
            'Ash-hadu an lâ ilâha illa-llâh, wa ash-hadu anna Muhammadan rasûlu-llâh : « Maa ngi seede ne amul '
                'yàlla ju dul Allah, te Muhammad mooy Yonentam. »',
            arabic: Formula.shahada),
        LearnStep('Julli (Salât)', 'Juróomi julli ci bés bi, ku nekk ci waxtoom : Suba, Tisbaar, Takkusaan, Timis ak Gée.',
            action: LearnAction.times),
        LearnStep('Asaka (Zakât)', 'At mu nekk, joxe 2,5 % ci alal ji am nisâb te yàgg at, ñi ko yelloo.'),
        LearnStep('Woor koor (Sawm)', 'Ci weeru koor, bul lekk, bul naan, bul séy, li dale fajar ba jant bi so.'),
        LearnStep('Aj (Hajj)', 'Dem Makka benn yoon ci sa giiru dund, su la sa yaram ak sa alal mayee.'),
      ]),
    ],
  ),
  LearnTopic(
    id: LearnIds.faith,
    title: 'Juróom-benni kenu ngëm',
    subtitle: 'Li jullit bi gëm (Imân)',
    intro: 'Ngëm mooy gëm ak sa xol bépp juróom-benni mbir, yi ñu jàngale ci hadiisu Jibrîl (Muslim).',
    sections: <LearnSection>[
      LearnSection('Gëm…', <LearnStep>[
        LearnStep('Allah', 'Yàlla kenn rekk, amul moroom, Mooy Bindkat bu lépp.'),
        LearnStep('Malaaka yi', 'Ñu ko bind ci leer, ñu ngi topp Allah, niki Jibrîl.'),
        LearnStep('Téere yi', 'Tawreet, Sabuur, Injiil ak Alxuraan, bi mujj, bi ñu wàcce ci Muhammad ﷺ.'),
        LearnStep('Yonent yi', 'Dale ci Aadama ba ci Muhammad ﷺ, ndamu yonent yi, ak Nooh, Ibraahiima, Muusaa ak Iisaa.'),
        LearnStep('Bés bu mujj bi', 'Dekki, àtte, Àjjana ak Safara.'),
        LearnStep('Dogal (Qadar)', 'Lépp lu xew, lu baax walla lu bon, ci coobareg Allah ak xamteem la.'),
      ]),
    ],
  ),
  LearnTopic(
    id: LearnIds.wudu,
    title: 'Jàpp (woudou)',
    subtitle: 'Setal sa bopp balaa ngay julli',
    intro: 'Dañuy jàpp ak ndox mu set balaa ñuy julli, bu sa jàpp dee. Dafay jël ñaari simili walla ñatt.',
    sections: <LearnSection>[
      LearnSection('Ndànk-ndànk', <LearnStep>[
        LearnStep('Niyya', 'Ci sa xol, yéene setal sa bopp ngir julli. Ne « Bismillâh ».', arabic: Formula.bismillah),
        LearnStep('Loxo yi', 'Raxas say loxo ba ci ponyet yi, ñetti yoon.'),
        LearnStep('Gémmiñ gi', 'Yëkk ndox ci sa gémmiñ, ñetti yoon.'),
        LearnStep('Bakkan bi', 'Fóotal tuuti ndox ci sa bakkan te génne ko, ñetti yoon.'),
        LearnStep('Kanam gi', 'Raxas sa kanam gépp, dale ci jë bi ba ci sikki, nopp ba nopp, ñetti yoon.'),
        LearnStep('Ñaari loxo yi', 'Raxas loxo ndijoor ba ci coude bi, ba noppi càmmooñ, ñetti yoon ku nekk.'),
        LearnStep('Bopp bi', 'Mas sa bopp ak loxo yu tooy, dale ci jë bi ba ci pëgg bi, delloo, benn yoon.'),
        LearnStep('Nopp yi', 'Ak ndox mu bees, mas biir ak ginnaaw nopp yi, benn yoon.'),
        LearnStep('Tànk yi', 'Raxas tànk ndijoor ba ci wóor bi, ba noppi càmmooñ, ñetti yoon ku nekk, ak diggante baaraam yi.'),
      ]),
      LearnSection('Li may jàpp dee', <LearnStep>[
        LearnStep('Dem duus', 'Saw, bàq walla ngelaw.'),
        LearnStep('Nelaw bu xóot', 'Walla daanu ba réer.'),
        LearnStep('Laal ak bëgg', 'Walla laal sa jëmm ak sa loxo.'),
      ], numbered: false),
    ],
    note: 'Su ñu séyee walla bu xoqum jigéen jeexee, sangu (ghusl) war na. Bu amul ndox, mën nga def tayammum ak suuf su set.',
  ),
  LearnTopic(
    id: LearnIds.salat,
    title: 'Naka lañuy julli',
    subtitle: 'Julli bu ñaari rakka, ndànk-ndànk',
    intro: 'Balaa ngay julli : nanga jàpp, sa yaram, say yére ak fa ngay julli set, nga sol bu baax te jublu Qibla (Makka).',
    sections: <LearnSection>[
      LearnSection('Benn rakka', <LearnStep>[
        LearnStep('Tàmbali', 'Taxaw, yéene julli bi, yékkati say loxo te ne « Allâhu akbar ».', arabic: Formula.takbir),
        LearnStep('Jàng', 'Jàng Fâtiha, ba noppi benn saar bu gàtt (ci ñaari rakka yu jëkk yi).', action: LearnAction.fatiha),
        LearnStep('Rukkóo', 'Ne « Allâhu akbar », sukk, say loxo ci say óom, sa ndigg jub, te ne « Subhâna rabbiya-l-\'azîm ».',
            arabic: Formula.ruku),
        LearnStep('Jóg', 'Ne « Sami\'a-llâhu li-man hamidah », ba noppi taxaw te ne « Rabbanâ wa laka-l-hamd ».',
            arabic: Formula.rise),
        LearnStep('Sujjóot', 'Ne « Allâhu akbar » te sujjóot : jë, bakkan, loxo, óom ak baaraamu tànk ci suuf. '
            'Ne « Subhâna rabbiya-l-a\'lâ ».', arabic: Formula.sujud),
        LearnStep('Toog', 'Toog tuuti di ne « Allâhu akbar ».'),
        LearnStep('Sujjóot ñaareel', 'Sujjóot beneen yoon, niki bu jëkk bi. Rakka bi jeex na.'),
      ]),
      LearnSection('Jeexal julli bi', <LearnStep>[
        LearnStep('Tashahhud', 'Ginnaaw ñaareelu rakka, toog te jàng tashahhud (« At-tahiyyâtu lillâh… »). '
            'Su julli bi amee ñatt walla ñeenti rakka, jóg te wéy.', action: LearnAction.duas),
        LearnStep('Salaam (Taslîm)', 'Ci mujj gi, toog te ne « As-salâmu \'alaykum », walbatiku ci sa ndijoor, ba noppi ci sa càmmooñ.',
            arabic: Formula.salam),
      ]),
      LearnSection('Juróomi julli yi', <LearnStep>[
        LearnStep('Suba (Fajar)', '2 rakka, ci kaw.'),
        LearnStep('Tisbaar', '4 rakka, ci suuf.'),
        LearnStep('Takkusaan', '4 rakka, ci suuf.'),
        LearnStep('Timis', '3 rakka, ñaar yu jëkk yi ci kaw.'),
        LearnStep('Gée', '4 rakka, ñaar yu jëkk yi ci kaw.'),
      ], numbered: false),
    ],
    note: 'Ci Senegaal, ñu bari dañuy topp mazhabu Maalik : ñu bari dañuy julli ak seeni loxo wàcc. Ngir jàng tashahhud, '
        'laajal ab imaam walla ab oustaz.',
  ),
  LearnTopic(
    id: LearnIds.duas,
    title: 'Li ñuy wax ci julli',
    subtitle: 'Tashahhud, julli ci Yonent bi ﷺ ak zikr',
    intro: 'Li ñuy wax bu ñuy toog ci mujjug julli bi, ak li ñuy wax ginnaaw ko. Mbind mu araab, ni ñuy ko jànge ak '
        'araf yu tubaab, ak lu mu tekki. Baamtu leen ndànk ba nga xam leen ci sa xel.',
    sections: <LearnSection>[
      LearnSection('Toog, balaa salaam', <LearnStep>[
        LearnStep('Tashahhud', 'At-tahiyyâtu lillâh, az-zâkiyâtu lillâh, at-tayyibâtu-s-salawâtu lillâh. As-salâmu \'alayka ayyuha-n-nabiyyu wa rahmatu-llâhi wa barakâtuh. As-salâmu \'alaynâ wa \'alâ \'ibâdi-llâhi-s-sâlihîn. Ash-hadu an lâ ilâha illa-llâhu wahdahu lâ sharîka lah, wa ash-hadu anna Muhammadan \'abduhu wa rasûluh. Lu mu tekki : nuyoo yi, jëf yu baax yi ak julli yi, Yàlla la. Jàmm ci yaw Yonent bi… '
            'Seede naa ne amul yàlla ju dul Yàlla, te Muhammad jaamam la ak ndawam.', arabic: Formula.tashahhud),
        LearnStep('Julli ci Yonent bi ﷺ', 'Ci mujjug tashahhud rekk. Allâhumma salli \'alâ Muhammadin wa \'alâ âli Muhammad, kamâ sallayta \'alâ Ibrâhîma wa \'alâ âli Ibrâhîm, wa bârik \'alâ Muhammadin wa \'alâ âli Muhammad, kamâ bârakta \'alâ Ibrâhîma wa \'alâ âli Ibrâhîm, fi-l-\'âlamîna innaka hamîdun majîd.', arabic: Formula.salawat),
        LearnStep('Ñaan', 'Balaa salaam, mën nga ñaan musiba : Allâhumma innî a\'ûdhu bika min \'adhâbi jahannam, wa min \'adhâbi-l-qabr, wa min fitnati-l-mahyâ wa-l-mamât, wa min sharri fitnati-l-masîhi-d-dajjâl.', arabic: Formula.refuge),
        LearnStep('Salaam', 'Ne « As-salâmu \'alaykum », walbatiku ci sa ndijoor, ba noppi ci sa càmmooñ.',
            arabic: Formula.salam),
      ]),
      LearnSection('Ginnaaw julli', <LearnStep>[
        LearnStep('Jéggalu', '« Astaghfiru-llâh », 3 yoon.', arabic: Formula.istighfar),
        LearnStep('Subhâna-llâh', '33 yoon.', arabic: Formula.subhanallah),
        LearnStep('Al-hamdu li-llâh', '33 yoon.', arabic: Formula.alhamdulillah),
        LearnStep('Allâhu akbar', '33 yoon.', arabic: Formula.takbir),
      ], numbered: false),
    ],
    note: 'Laajal imaam walla oustaz mu xool sa jàng, mu jubbanti sa kàddu.',
  ),
  LearnTopic(
    id: LearnIds.farata,
    title: 'Farata ak sunna',
    subtitle: 'Li war, ak li ñu digal',
    intro: 'Farata (fard) war na : su desee, jëf ji baaxul. Sunna mooy jëfu Yonent bi ﷺ bu ñu digal lool. '
        'Mazhabu Maalik (Al-Akhdarî).',
    sections: <LearnSection>[
      LearnSection('Farata jàpp (7)', <LearnStep>[
        LearnStep('Niyya', 'Bi ngay raxas sa kanam.'),
        LearnStep('Raxas kanam gi', ''),
        LearnStep('Raxas ñaari loxo yi', 'Ba ci coude yi.'),
        LearnStep('Mas bopp bi bépp', ''),
        LearnStep('Raxas tànk yi', 'Ba ci wóor yi.'),
        LearnStep('Moomu (dalk)', 'Jéll sa loxo ci bépp cér bu ngay raxas.'),
        LearnStep('Bul taxaw (fawr)', 'Bul bàyyi benn cér wow balaa ngay def beneen.'),
      ]),
      LearnSection('Sunna jàpp', <LearnStep>[
        LearnStep('Raxas loxo yi ci njëlbéen', ''),
        LearnStep('Yëkk ndox ci gémmiñ, fóotal ak génne ci bakkan', ''),
        LearnStep('Delloo mas bopp bi', 'Dale ci pëgg bi ba ci jë bi.'),
        LearnStep('Mas nopp yi ak ndox mu bees', ''),
        LearnStep('Topp tolluwaay farata yi', ''),
      ], numbered: false),
      LearnSection('Farata julli', <LearnStep>[
        LearnStep('Niyya ak « Allâhu akbar » bu jëkk', 'Taxaw.'),
        LearnStep('Jàng Fâtiha', 'Taxaw, ci rakka bu nekk.'),
        LearnStep('Rukkóo ak jóg ci', ''),
        LearnStep('Sujjóot yi ak toog ci seen diggante', ''),
        LearnStep('Salaam bu mujj', 'Toog.'),
        LearnStep('Dal (tuma\'nîna)', 'Dal tuuti ci bépp taxawaay.'),
        LearnStep('Tolluwaay', 'Def lépp ci palaasam.'),
      ]),
      LearnSection('Sunna julli', <LearnStep>[
        LearnStep('Jàng saar ginnaaw Fâtiha', 'Ci ñaari rakka yu jëkk yi.'),
        LearnStep('Ci kaw walla ci suuf', 'Ni julli bi tëralee.'),
        LearnStep('Yeneen « Allâhu akbar » yi', 'Ak « Sami\'a-llâhu li-man hamidah ».'),
        LearnStep('Ñaari tashahhud yi ak seen toog', ''),
      ], numbered: false),
    ],
    note: 'Ku fàtte sunna bu am solo, dangay def sujjóotu fàtte (sujûd as-sahw). Laajal sa imaam.',
  ),
  LearnTopic(
    id: LearnIds.makkah,
    title: 'Gindikaayu Makka',
    subtitle: 'Waajal tukki bi, ba noppi Umra ak Aj',
    intro: 'Aj am na at mu nekk, 8 ba 13 Dhûl-Hijja (Tabaski). Umra mën nañu ko def ci at mi yépp. Demal ak agence '
        'bu ñu nangu, te toppal sa gindikat.',
    sections: <LearnSection>[
      LearnSection('Balaa ngay dem', <LearnStep>[
        LearnStep('Niyya', 'Dem ngir Allah, ak alal ju dagan, ba noppi fey say bor te jéggalante.'),
        LearnStep('Kayit yi', 'Paaspoor bu yàgg 6 weer walla lu ëpp ak visa Aj walla Umra, ci agence bu ñu nangu.'),
        LearnStep('Wér-gi-yaram', 'Vaksin méningite (war na), seetlu doktoor, say garab ak seen ordonnance.'),
        LearnStep('Bagaas yi', 'Góor yi, ñaari dendu ndimo yu weex (ihrâm). Dàll, sac bu tuuti, gourde.'),
        LearnStep('Jàng ay jëf', 'Jàng gindikaay bii, topp jàngi sa agence walla sa jàkka.'),
      ]),
      LearnSection('Umra, fa', <LearnStep>[
        LearnStep('Ihrâm ci mîqât', 'Sangu, sol ihrâm, yéene te ne talbiya « Labbayka-llâhumma labbayk ».',
            arabic: Formula.talbiya),
        LearnStep('Tawaaf', 'Wër Kaaba juróom-ñaari yoon, dale ci Doj wu ñuul wi, Kaaba ci sa càmmooñ.'),
        LearnStep('Ñaari rakka', 'Julli ñaari rakka ginnaaw Maqâm Ibrâhîm su mënee, ba noppi naan ndoxu Zamzam.'),
        LearnStep('Sa\'y', 'Dox juróom-ñaari yoon ci diggante Safâ ak Marwa, dale ci Safâ.'),
        LearnStep('Watu', 'Góor yi wat walla gàttal, jigéen ñi dagg tuuti kawar. Umra bi jeex na.'),
      ]),
      LearnSection('Bési Aj', <LearnStep>[
        LearnStep('8 Dhûl-Hijja · Minâ', 'Ci ihrâm, dem Minâ te julli fa.'),
        LearnStep('9 · Arafat', 'Bés bu mag bi : taxaw Arafat ba jant bi so, di ñaan. Ba noppi fanaan Muzdalifa.'),
        LearnStep('10 · Tabaski', 'Sànni juróom-ñaari doj ci jamra bu mag bi, rendi, wat, ba noppi tawaaf al-ifâda ak sa\'y.'),
        LearnStep('11 ba 13 · Minâ', 'Bés bu nekk, sànni juróom-ñaari doj ci ñatti jamra yi ku nekk.'),
        LearnStep('Balaa ngay dellu', 'Tawaafu cofeel (al-wadâ\') ci Kaaba.'),
      ]),
    ],
    note: 'Aj-kat yu bari dañuy siyaare jàkkab Yonent bi ﷺ ca Madiina : dañu ko digal, waaye du jëfu Aj.',
  ),
];
