part of 'dhikr.dart';

// Hafs counts from Nafar quran_surahs.json. Hizb starts checked against kuran.ca/juz-hizb.
const _lengths = <int>[7,286,200,176,120,165,206,75,129,109,123,111,43,52,99,128,111,110,98,135,112,78,118,64,77,227,93,88,69,60,34,30,73,54,45,83,182,88,75,85,54,53,89,59,37,35,38,29,18,45,60,49,62,55,78,96,29,22,24,13,14,11,11,18,12,12,30,52,52,44,28,28,20,56,40,31,50,40,46,42,29,19,36,25,22,17,19,26,30,20,15,21,11,8,8,19,5,8,8,11,11,8,3,9,5,4,7,3,6,3,5,4,5,6];
const _hizb = <int>[1,82,149,210,260,308,386,464,517,581,641,696,751,825,900,955,1042,1125,1201,1269,1328,1390,1479,1557,1649,1726,1803,1952,2030,2128,2215,2349,2484,2596,2674,2812,2876,3043,3215,3303,3386,3491,3564,3630,3733,3933,4090,4174,4265,4349,4511,4601,4706,4902,5105,5178,5242,5448,5673,5949,6237];
int verseStart(String unit, int n) => unit == 'verse' ? n : _hizb[(n - 1) * (unit == 'juz' ? 2 : 1)];
({int surah,int verse}) verseAt(int n) {
  for (var i = 0; i < _lengths.length; i++) {
    if (n <= _lengths[i]) return (surah:i+1, verse:n);
    n -= _lengths[i];
  }
  throw RangeError('Référence hors du Coran');
}
String _ref(int n) {
  final r = verseAt(n);
  return '${r.surah}:${r.verse}';
}
String rangeText(String unit, int a, int n) {
  final prefix = unit == 'verse' ? '' : '${unit == 'juz' ? 'Juz' : 'Hizb'} $a${n > 1 ? '–${a+n-1}' : ''} · ';
  return '$prefix${_ref(verseStart(unit,a))} → ${_ref(verseStart(unit,a+n)-1)}';
}
int? _parse(String s) {
  final parts = s.trim().split(':');
  if (parts.length != 2) return null;
  final a = int.tryParse(parts.first) ?? 0, b = int.tryParse(parts.last) ?? 0;
  if (a < 1 || a > 114 || b < 1 || b > _lengths[a-1]) return null;
  return _lengths.take(a-1).fold<int>(b,(x,y) => x+y);
}

Future<_Plan?> _reading(BuildContext context, _Map people) {
  final chosen = people.keys.toSet();
  var unit = 'juz', first = '1:1', last = '114:6';
  return showDialog<_Plan>(context:context, builder:(c) => StatefulBuilder(builder:(c,update) {
    final a = unit == 'verse' ? _parse(first) : 1;
    final b = unit == 'verse' ? _parse(last) : (unit == 'juz' ? 30 : 60);
    final count = a == null || b == null ? 0 : b-a+1;
    final ok = chosen.isNotEmpty && count >= chosen.length;
    return AlertDialog(title:const Text('Lecture partagée · Hafs'),
      content:SingleChildScrollView(child:Column(mainAxisSize: MainAxisSize.min,children:<Widget>[
        Wrap(spacing:6,children:<Widget>[
          for (final e in const <String,String>{'juz':'30 juz','hizb':'60 hizb','verse':'Versets'}.entries)
            ChoiceChip(label:Text(e.value),selected:unit==e.key,onSelected:(_)=>update(()=>unit=e.key)),
        ]),
        if(unit=='verse') ...<Widget>[
          TextFormField(initialValue:first,decoration:const InputDecoration(labelText:'Début · sourate:verset'),
            onChanged:(v)=>update(()=>first=v)),
          TextFormField(initialValue:last,decoration:const InputDecoration(labelText:'Fin comprise · sourate:verset'),
            onChanged:(v)=>update(()=>last=v)),
        ],
        Text('${chosen.length} lecteurs · ${math.max(0,count)} unités'),
        for(final e in people.entries) CheckboxListTile(title:Text(e.value as String),
          value:chosen.contains(e.key),onChanged:(v)=>update((){
            if(v==true){chosen.add(e.key);}else{chosen.remove(e.key);}
          })),
        if (!ok) const Text('Vérifie les références et sélectionne au moins un lecteur, avec une unité minimum par personne.'),
      ])),
      actions:<Widget>[
        TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Annuler')),
        FilledButton(onPressed:!ok ? null : ()=>Navigator.pop(c,_Plan(
          'Coran · ${unit=='verse' ? 'versets' : unit}',count,chosen.toList(),unit:unit,first:a!)),
          child:const Text('Aperçu')),
      ]);
  }));
}

class _Reader extends ConsumerStatefulWidget {
  const _Reader(this.unit,this.start,this.n);
  final String unit;
  final int start,n;
  @override
  ConsumerState<_Reader> createState()=>_ReaderState();
}
class _ReaderState extends ConsumerState<_Reader> {
  late final int first=verseStart(widget.unit,widget.start);
  late final int last=verseStart(widget.unit,widget.start+widget.n)-1;
  int current=0,end=0;
  late Future<MushafPage> page;
  @override
  void initState(){super.initState();page=_begin();}
  Future<MushafPage> _begin() async {
    final repo=ref.read(mushafRepositoryProvider);
    final index=await repo.pageIndex();
    current=index.pageOf(verseAt(first));
    end=index.pageOf(verseAt(last));
    return repo.page(current);
  }
  void _move(int delta)=>setState((){
    current+=delta;
    page=current==0 ? _begin() : ref.read(mushafRepositoryProvider).page(current);
  });
  late final int initialPage=current;
  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:Text(rangeText(widget.unit,widget.start,widget.n))),
    body:SafeArea(child:FutureBuilder<MushafPage>(future:page,builder:(c,s){
      if(s.connectionState!=ConnectionState.done) return const Center(child:CircularProgressIndicator());
      if(s.hasError) return Center(child:OutlinedButton(onPressed:()=>_move(0),child:const Text('Réessayer')));
      final lines=s.requireData.verses.where((v){
        final i=_parse('${v.surah}:${v.number}')!;
        return i>=first && i<=last;
      }).toList();
      if(lines.isEmpty) return const Center(child:Text('Passage indisponible'));
      return ListView(key:ValueKey<int>(current),padding:const EdgeInsets.all(20),children:<Widget>[
        Text('Hafs · Page $current / $end · Complexe du Roi Fahd via quranenc.com'),
        for(final v in lines) ...<Widget>[
          Text('${v.surah}:${v.number}'),
          Text(v.text,textDirection:TextDirection.rtl,style:const TextStyle(fontFamily:'Amiri Quran',fontSize:30,height:2)),
          const Divider(),
        ],
        if(current!=end) FilledButton(onPressed:()=>_move(1),child:const Text('Page suivante'))
        else FilledButton(onPressed:()=>Navigator.pop(context,true),child:const Text('J’ai lu ce passage')),
        if(current>initialPage) TextButton(onPressed:()=>_move(-1),child:const Text('Page précédente')),
      ]);
    })));
}
