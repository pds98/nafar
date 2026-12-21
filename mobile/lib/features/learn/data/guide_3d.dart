import 'dart:ui' show Offset;

import 'learn_models.dart';

/// Which side of the body a 3D picture shows, for the small "right / left" marker.
enum BodySide { rightHand, leftHand, rightArm, leftArm, rightFoot, leftFoot, headRight, headLeft }

extension BodySideX on BodySide {
  bool get isRight => this == BodySide.rightHand || this == BodySide.rightArm || this == BodySide.rightFoot || this == BodySide.headRight;
}

/// A movement drawn on top of a 3D picture. Points are fractions of the picture (0..1, from the top left).
/// [roundTrip] draws a head at both ends and moves the light back and forth.
class Guide3dArrow {
  const Guide3dArrow(this.points, {this.roundTrip = true});

  final List<Offset> points;
  final bool roundTrip;
}

/// One 3D picture of a step: the part to look at, the side used and the movement.
class Guide3dFrame {
  const Guide3dFrame(this.image, {this.side, this.focus, this.arrows = const <Guide3dArrow>[]});

  /// File name in assets/images/learn/3d, without extension.
  final String image;
  final BodySide? side;

  /// Centre of the part that is washed or wiped, as a fraction of the picture: a ring pulses there.
  final Offset? focus;
  final List<Guide3dArrow> arrows;
}

/// [dir] is the folder of the chosen look ([GuideLook.dir]), empty for the default figure.
String guide3dAsset(String key, [String dir = '']) => 'assets/images/learn/3d/$dir$key.webp';

/// 3D pictures (Higgsfield) per guide: section index -> for each step, its pictures in order.
/// The same pictures serve every language.
const guide3dFrames = <String, Map<int, List<List<Guide3dFrame>>>>{
  LearnIds.wudu: <int, List<List<Guide3dFrame>>>{
    0: <List<Guide3dFrame>>[
      <Guide3dFrame>[
        Guide3dFrame('w1'),
      ],
      <Guide3dFrame>[
        Guide3dFrame('w2', side: BodySide.rightHand, focus: Offset(0.5, 0.54), arrows: <Guide3dArrow>[
          Guide3dArrow(<Offset>[Offset(0.32, 0.6), Offset(0.55, 0.58), Offset(0.8, 0.56)])
        ]),
        Guide3dFrame('w2b', side: BodySide.leftHand, focus: Offset(0.5, 0.54), arrows: <Guide3dArrow>[
          Guide3dArrow(<Offset>[Offset(0.68, 0.6), Offset(0.45, 0.58), Offset(0.2, 0.56)])
        ]),
      ],
      <Guide3dFrame>[
        Guide3dFrame('w3', side: BodySide.rightHand, focus: Offset(0.47, 0.57), arrows: <Guide3dArrow>[
          Guide3dArrow(<Offset>[Offset(0.2, 0.72), Offset(0.3, 0.64), Offset(0.42, 0.6)])
        ]),
      ],
      <Guide3dFrame>[
        Guide3dFrame('w4', side: BodySide.rightHand, focus: Offset(0.33, 0.52), arrows: <Guide3dArrow>[
          Guide3dArrow(<Offset>[Offset(0.13, 0.58), Offset(0.22, 0.54), Offset(0.29, 0.53)])
        ]),
        Guide3dFrame('w4b', side: BodySide.leftHand, focus: Offset(0.3, 0.51), arrows: <Guide3dArrow>[
          Guide3dArrow(<Offset>[Offset(0.3, 0.56), Offset(0.27, 0.66), Offset(0.2, 0.76)])
        ]),
      ],
      <Guide3dFrame>[
        Guide3dFrame('w5', focus: Offset(0.5, 0.4), arrows: <Guide3dArrow>[
          Guide3dArrow(<Offset>[Offset(0.5, 0.24), Offset(0.5, 0.38), Offset(0.5, 0.53)]),
          Guide3dArrow(<Offset>[Offset(0.36, 0.4), Offset(0.5, 0.42), Offset(0.64, 0.4)])
        ]),
      ],
      <Guide3dFrame>[
        Guide3dFrame('w6b', side: BodySide.rightArm, arrows: <Guide3dArrow>[
          Guide3dArrow(<Offset>[Offset(0.15, 0.6), Offset(0.5, 0.52), Offset(0.85, 0.4)])
        ]),
        Guide3dFrame('w6', side: BodySide.leftArm, arrows: <Guide3dArrow>[
          Guide3dArrow(<Offset>[Offset(0.85, 0.6), Offset(0.5, 0.52), Offset(0.15, 0.4)])
        ]),
      ],
      <Guide3dFrame>[
        Guide3dFrame('w7', focus: Offset(0.42, 0.3), arrows: <Guide3dArrow>[
          Guide3dArrow(<Offset>[Offset(0.22, 0.31), Offset(0.42, 0.16), Offset(0.66, 0.32)])
        ]),
      ],
      <Guide3dFrame>[
        Guide3dFrame('w8', focus: Offset(0.48, 0.25), arrows: <Guide3dArrow>[
          Guide3dArrow(<Offset>[
            Offset(0.43, 0.16),
            Offset(0.56, 0.17),
            Offset(0.58, 0.28),
            Offset(0.51, 0.39),
            Offset(0.44, 0.36)
          ])
        ]),
      ],
      <Guide3dFrame>[
        Guide3dFrame('w9', side: BodySide.rightFoot, focus: Offset(0.3, 0.6), arrows: <Guide3dArrow>[
          Guide3dArrow(<Offset>[Offset(0.22, 0.58), Offset(0.5, 0.55), Offset(0.8, 0.45)])
        ]),
        Guide3dFrame('w9b', side: BodySide.leftFoot, focus: Offset(0.7, 0.6), arrows: <Guide3dArrow>[
          Guide3dArrow(<Offset>[Offset(0.78, 0.58), Offset(0.5, 0.55), Offset(0.2, 0.45)])
        ]),
      ],
    ],
  },
  LearnIds.salat: <int, List<List<Guide3dFrame>>>{
    0: <List<Guide3dFrame>>[
      <Guide3dFrame>[Guide3dFrame('s1')],
      <Guide3dFrame>[Guide3dFrame('s2')],
      <Guide3dFrame>[Guide3dFrame('s3')],
      <Guide3dFrame>[Guide3dFrame('s4')],
      <Guide3dFrame>[Guide3dFrame('s5')],
      <Guide3dFrame>[Guide3dFrame('s6')],
      <Guide3dFrame>[Guide3dFrame('s5')],
    ],
    1: <List<Guide3dFrame>>[
      <Guide3dFrame>[Guide3dFrame('s8')],
      // Taslim: the head turns right, then left (s9b is s9 mirrored).
      <Guide3dFrame>[
        Guide3dFrame('s9', side: BodySide.headRight),
        Guide3dFrame('s9b', side: BodySide.headLeft),
      ],
    ],
  },
};

bool hasGuide3d(String topicId) => guide3dFrames.containsKey(topicId);

/// The steps of a guide that have 3D pictures, in order, each with its pictures.
List<(LearnStep, List<Guide3dFrame>)> guide3dSteps(LearnTopic topic) {
  final sections = guide3dFrames[topic.id] ?? const <int, List<List<Guide3dFrame>>>{};
  final out = <(LearnStep, List<Guide3dFrame>)>[];
  for (var s = 0; s < topic.sections.length; s++) {
    final frames = sections[s];
    if (frames == null) continue;
    final steps = topic.sections[s].steps;
    for (var i = 0; i < steps.length && i < frames.length; i++) {
      out.add((steps[i], frames[i]));
    }
  }
  return out;
}
