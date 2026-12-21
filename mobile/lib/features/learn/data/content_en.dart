import 'learn_models.dart';

const learnEn = <LearnTopic>[
  LearnTopic(
    id: LearnIds.pillars,
    title: 'The 5 pillars of Islam',
    subtitle: 'The foundations every Muslim practises',
    intro: 'Islam stands on five pillars, named by the Prophet ﷺ in a well-known hadith (reported by Al-Bukhari and Muslim).',
    sections: <LearnSection>[
      LearnSection('The five pillars', <LearnStep>[
        LearnStep('Shahada, the testimony of faith',
            'Ash-hadu an la ilaha illa-llah, wa ash-hadu anna Muhammadan rasulu-llah: "I bear witness that there is no god '
                'but Allah, and that Muhammad is His messenger."',
            arabic: Formula.shahada),
        LearnStep('Prayer (Salat)', 'Five prayers a day, each in its time: Subh, Dhuhr, Asr, Maghrib and Isha.',
            action: LearnAction.times),
        LearnStep('Almsgiving (Zakat)',
            'Each year, give 2.5% of savings that have stayed above the threshold (nisab) for a year, to those entitled to it.'),
        LearnStep('Fasting in Ramadan (Sawm)',
            'During Ramadan, no food, drink or intimacy from dawn until sunset.'),
        LearnStep('Pilgrimage (Hajj)', 'Go to Makkah once in a lifetime, for those physically and financially able.'),
      ]),
    ],
  ),
  LearnTopic(
    id: LearnIds.faith,
    title: 'The 6 pillars of faith',
    subtitle: 'What the believer believes in (Iman)',
    intro: 'Faith is believing with all one\'s heart in six things, taught in the hadith of Jibril (reported by Muslim).',
    sections: <LearnSection>[
      LearnSection('Believing in…', <LearnStep>[
        LearnStep('Allah', 'The One God, with no partner, Creator of all things.'),
        LearnStep('His angels', 'Created from light, they obey Allah, like Jibril (Gabriel).'),
        LearnStep('His books', 'The Torah, the Psalms, the Gospel and the Quran, the last, revealed to Muhammad ﷺ.'),
        LearnStep('His messengers', 'From Adam to Muhammad ﷺ, the seal of the prophets, through Nuh, Ibrahim, Musa and \'Isa.'),
        LearnStep('The Last Day', 'Resurrection, judgement, Paradise and Hell.'),
        LearnStep('Destiny (Qadar)', 'All that happens, good or bad, happens by Allah\'s will and knowledge.'),
      ]),
    ],
  ),
  LearnTopic(
    id: LearnIds.wudu,
    title: 'Ablutions',
    subtitle: 'Purify yourself before prayer, step by step',
    intro: 'Ablutions (wudu) are made with clean water before praying, when you are no longer in a state of purity. '
        'They take two to three minutes.',
    sections: <LearnSection>[
      LearnSection('Step by step', <LearnStep>[
        LearnStep('Intention', 'In your heart, intend to purify yourself for prayer. Say "Bismillah".', arabic: Formula.bismillah),
        LearnStep('Hands', 'Wash the hands up to the wrists, 3 times.'),
        LearnStep('Mouth', 'Rinse the mouth, 3 times.'),
        LearnStep('Nose', 'Draw a little water into the nose and blow it out, 3 times.'),
        LearnStep('Face', 'Wash the whole face, from the top of the forehead to the chin and from ear to ear, 3 times.'),
        LearnStep('Arms', 'Wash the right arm including the elbow, then the left, 3 times each.'),
        LearnStep('Head', 'Pass wet hands over the head, from the forehead to the nape and back, once.'),
        LearnStep('Ears', 'With fresh water, wipe the inside and back of the ears, once.'),
        LearnStep('Feet', 'Wash the right foot including the ankle, then the left, 3 times each, between the toes too.'),
      ]),
      LearnSection('What breaks ablutions', <LearnStep>[
        LearnStep('Going to the toilet', 'Urine, stool or wind.'),
        LearnStep('Deep sleep', 'Or losing consciousness.'),
        LearnStep('Touching with desire', 'Or touching one\'s private parts with the hand.'),
      ], numbered: false),
    ],
    note: 'After intimacy or the end of menstruation, the full bath (ghusl) is required. Without water, tayammum with '
        'clean earth can be made.',
  ),
  LearnTopic(
    id: LearnIds.salat,
    title: 'How to pray',
    subtitle: 'A 2-rak\'a prayer, step by step',
    intro: 'Before praying: be in a state of ablution, with body, clothes and place clean, be covered and face the Qibla (Makkah).',
    sections: <LearnSection>[
      LearnSection('One rak\'a', <LearnStep>[
        LearnStep('Begin', 'Standing, intend the prayer, raise the hands and say "Allahu akbar".', arabic: Formula.takbir),
        LearnStep('Recite', 'Recite Al-Fatiha, then a short surah (in the first two rak\'as).', action: LearnAction.fatiha),
        LearnStep('Bow (Ruku\')', 'Say "Allahu akbar", bow with hands on knees and back straight, and say '
            '"Subhana rabbiya-l-\'azim".', arabic: Formula.ruku),
        LearnStep('Rise', 'Say "Sami\'a-llahu li-man hamidah", then standing "Rabbana wa laka-l-hamd".', arabic: Formula.rise),
        LearnStep('Prostrate (Sujud)', 'Say "Allahu akbar" and put forehead, nose, hands, knees and toes on the ground. '
            'Say "Subhana rabbiya-l-a\'la".', arabic: Formula.sujud),
        LearnStep('Sit', 'Sit up briefly, saying "Allahu akbar".'),
        LearnStep('Prostrate again', 'A second prostration, like the first. The rak\'a is complete.'),
      ]),
      LearnSection('Ending the prayer', <LearnStep>[
        LearnStep('Tashahhud', 'After the 2nd rak\'a, stay seated and recite the tashahhud ("At-tahiyyatu lillah…"). '
            'In a 3- or 4-rak\'a prayer, then stand up and continue.', action: LearnAction.duas),
        LearnStep('Salutation (Taslim)', 'At the end, seated, say "As-salamu \'alaykum" turning the head to the right, then to the left.',
            arabic: Formula.salam),
      ]),
      LearnSection('The five prayers', <LearnStep>[
        LearnStep('Subh (Fajr)', '2 rak\'as, aloud.'),
        LearnStep('Dhuhr', '4 rak\'as, silently.'),
        LearnStep('Asr', '4 rak\'as, silently.'),
        LearnStep('Maghrib', '3 rak\'as, the first two aloud.'),
        LearnStep('Isha', '4 rak\'as, the first two aloud.'),
      ], numbered: false),
    ],
    note: 'In Senegal most people follow the Maliki school: many pray with arms at their sides. To learn the tashahhud by '
        'heart, ask an imam or a teacher (oustaz).',
  ),
  LearnTopic(
    id: LearnIds.duas,
    title: 'What to say in prayer',
    subtitle: 'Tashahhud, prayer on the Prophet ﷺ and dhikr',
    intro: 'What is said seated at the end of the prayer, then right after it: the Arabic text, how to read it in Latin '
        'letters and its meaning. Repeat them softly until you know them by heart.',
    sections: <LearnSection>[
      LearnSection('Seated, before the salutation', <LearnStep>[
        LearnStep('Tashahhud', 'At-tahiyyâtu lillâh, az-zâkiyâtu lillâh, at-tayyibâtu-s-salawâtu lillâh. As-salâmu \'alayka ayyuha-n-nabiyyu wa rahmatu-llâhi wa barakâtuh. As-salâmu \'alaynâ wa \'alâ \'ibâdi-llâhi-s-sâlihîn. Ash-hadu an lâ ilâha illa-llâhu wahdahu lâ sharîka lah, wa ash-hadu anna Muhammadan \'abduhu wa rasûluh. Meaning: greetings, good deeds and prayers belong to Allah. Peace be upon you, '
            'O Prophet… I bear witness that there is no god but Allah and that Muhammad is His servant and messenger.',
            arabic: Formula.tashahhud),
        LearnStep('Prayer on the Prophet ﷺ', 'In the last tashahhud only. Allâhumma salli \'alâ Muhammadin wa \'alâ âli Muhammad, kamâ sallayta \'alâ Ibrâhîma wa \'alâ âli Ibrâhîm, wa bârik \'alâ Muhammadin wa \'alâ âli Muhammad, kamâ bârakta \'alâ Ibrâhîma wa \'alâ âli Ibrâhîm, fi-l-\'âlamîna innaka hamîdun majîd.', arabic: Formula.salawat),
        LearnStep('A supplication', 'Before the salutation you may seek protection: Allâhumma innî a\'ûdhu bika min \'adhâbi jahannam, wa min \'adhâbi-l-qabr, wa min fitnati-l-mahyâ wa-l-mamât, wa min sharri fitnati-l-masîhi-d-dajjâl.', arabic: Formula.refuge),
        LearnStep('Salutation', 'Say "As-salamu \'alaykum" turning the head to the right, then to the left.',
            arabic: Formula.salam),
      ]),
      LearnSection('After the prayer', <LearnStep>[
        LearnStep('Ask forgiveness', '"Astaghfiru-llah", 3 times.', arabic: Formula.istighfar),
        LearnStep('Subhana-llah', '33 times: glory be to Allah.', arabic: Formula.subhanallah),
        LearnStep('Al-hamdu li-llah', '33 times: praise be to Allah.', arabic: Formula.alhamdulillah),
        LearnStep('Allahu akbar', '33 times: Allah is the greatest.', arabic: Formula.takbir),
      ], numbered: false),
    ],
    note: 'Have an imam or an oustaz check your recitation: they will correct the pronunciation.',
  ),
  LearnTopic(
    id: LearnIds.farata,
    title: 'Farata and sunna',
    subtitle: 'What is obligatory, what is recommended',
    intro: 'A farata (fard) is obligatory: without it the act is not valid. A sunna is a strongly recommended practice of the '
        'Prophet ﷺ. Points from the Maliki school (Al-Akhdari).',
    sections: <LearnSection>[
      LearnSection('Farata of ablutions (7)', <LearnStep>[
        LearnStep('Intention', 'When washing the face.'),
        LearnStep('Wash the face', ''),
        LearnStep('Wash the arms', 'Up to and including the elbows.'),
        LearnStep('Wipe the whole head', ''),
        LearnStep('Wash the feet', 'Up to and including the ankles.'),
        LearnStep('Rub (dalk)', 'Pass the hand over each washed part.'),
        LearnStep('No pause (fawr)', 'Do not let one part dry before the next.'),
      ]),
      LearnSection('Sunna of ablutions', <LearnStep>[
        LearnStep('Wash the hands first', ''),
        LearnStep('Rinse the mouth, draw in and blow out water from the nose', ''),
        LearnStep('Wipe the head back again', 'From the nape to the forehead.'),
        LearnStep('Wipe the ears with fresh water', ''),
        LearnStep('Keep the farata in order', ''),
      ], numbered: false),
      LearnSection('Farata of prayer', <LearnStep>[
        LearnStep('Intention and the first "Allahu akbar"', 'Standing.'),
        LearnStep('Recite Al-Fatiha', 'Standing, in every rak\'a.'),
        LearnStep('Bowing and rising from it', ''),
        LearnStep('The prostrations and sitting between them', ''),
        LearnStep('The final salutation', 'Seated.'),
        LearnStep('Calm (tuma\'nina)', 'Stay still for a moment in each position.'),
        LearnStep('Right order', 'Each movement in its place.'),
      ]),
      LearnSection('Sunna of prayer', <LearnStep>[
        LearnStep('A surah after Al-Fatiha', 'In the first two rak\'as.'),
        LearnStep('Aloud or silently', 'Depending on the prayer.'),
        LearnStep('The other "Allahu akbar"', 'And "Sami\'a-llahu li-man hamidah".'),
        LearnStep('Both tashahhuds and their sittings', ''),
      ], numbered: false),
    ],
    note: 'Forgetting an important sunna is made up with the prostrations of forgetfulness (sujud as-sahw). Ask your imam.',
  ),
  LearnTopic(
    id: LearnIds.makkah,
    title: 'Makkah guide',
    subtitle: 'Prepare the journey, then Umrah and Hajj',
    intro: 'Hajj takes place every year from 8 to 13 Dhul-Hijja. Umrah can be made all year. Travel with an approved agency '
        'and follow its guide there.',
    sections: <LearnSection>[
      LearnSection('Before leaving', <LearnStep>[
        LearnStep('Intention', 'Go for Allah, with lawful money, after settling debts and asking forgiveness.'),
        LearnStep('Papers', 'A passport valid for more than 6 months and a Hajj or Umrah visa, through an approved agency.'),
        LearnStep('Health', 'Meningitis vaccine (required), a check-up, your medicines and their prescription.'),
        LearnStep('Luggage', 'For men, two pieces of white cloth (ihram). Sandals, a small bag, a water bottle.'),
        LearnStep('Learn the rites', 'Read this guide, follow your agency\'s or mosque\'s classes.'),
      ]),
      LearnSection('Umrah, on site', <LearnStep>[
        LearnStep('Ihram at the miqat', 'Wash, put on the ihram clothes, make the intention and say the talbiya '
            '"Labbayka-llahumma labbayk".', arabic: Formula.talbiya),
        LearnStep('Tawaf', 'Walk 7 times around the Kaaba, starting from the Black Stone, the Kaaba on your left.'),
        LearnStep('Two rak\'as', 'Pray two rak\'as behind Maqam Ibrahim if possible, then drink Zamzam water.'),
        LearnStep('Sa\'y', 'Walk 7 times between Safa and Marwa, starting at Safa.'),
        LearnStep('Cut the hair', 'Men shave or shorten, women cut a lock. The Umrah is complete.'),
      ]),
      LearnSection('The days of Hajj', <LearnStep>[
        LearnStep('8 Dhul-Hijja · Mina', 'In ihram, go to Mina and pray there.'),
        LearnStep('9 · Arafat', 'The great day: stay at Arafat until sunset, in supplication. Then spend the night at Muzdalifa.'),
        LearnStep('10 · Eid', 'Throw 7 pebbles at the large pillar, sacrifice, shave, then make tawaf al-ifada and sa\'y.'),
        LearnStep('11 to 13 · Mina', 'Each day, throw 7 pebbles at each of the three pillars.'),
        LearnStep('Before leaving', 'The farewell tawaf (al-wada\') around the Kaaba.'),
      ]),
    ],
    note: 'Many pilgrims also visit the Prophet\'s ﷺ mosque in Madinah: it is recommended, but it is not a rite of Hajj.',
  ),
];
