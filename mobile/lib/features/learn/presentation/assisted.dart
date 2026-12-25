import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:just_audio/just_audio.dart';
import 'package:video_player/video_player.dart';

import '../../../core/api/api_client.dart';
import '../../../core/models/mushaf.dart';
import '../../mushaf/data/mushaf_repository.dart';
import '../data/guide_3d.dart';
import '../data/learn_content.dart';
import 'guide_3d_overlay.dart';

const cycles = <String,int>{
  'Subh · Fajr':2, 'Dhuhr · Tisbaar':4, 'Asr · Takkusaan':4,
  'Maghrib · Timis':3, 'Icha · Gée':4,
};

class PrayerCue {
  const PrayerCue(this.round,this.image,this.title,this.words,{this.surah=0,this.verse=0});
  final int round,surah,verse;
  final String image,title,words;
}

List<PrayerCue> lesson(int rounds) {
  const k=Formula.takbir;
  final out=<PrayerCue>[const PrayerCue(1,'s1','Takbir d’ouverture',k)];
  for(var i=1;i<=rounds;i++){
    void add(String image,String title,String words)=>out.add(PrayerCue(i,image,title,words));
    if(i>1) add('s4','Se relever pour la suite',k);
    for(final s in <int>[1,if(i<=2) 112]){
      final n=s==1?7:4;
      for(var v=1;v<=n;v++){
        out.add(PrayerCue(i,'s2','${s==1?'Al-Fatiha':'Al-Ikhlas'} · $v / $n','',surah:s,verse:v));
      }
    }
    add('s3','S’incliner','$k، ${Formula.ruku}');
    add('s4','Se redresser',Formula.rise);
    add('s5','Première prosternation','$k، ${Formula.sujud}');
    add('s6','S’asseoir entre les deux prosternations',k);
    add('s5','Deuxième prosternation','$k، ${Formula.sujud}');
    if(i==2 || i==rounds) {
      add('s8',i==rounds?'Assise finale':'Assise intermédiaire',k);
      add('s8','Tashahhud',Formula.tashahhud);
    }
  }
  out.addAll(<PrayerCue>[
    PrayerCue(rounds,'s8','Prière sur le Prophète ﷺ',Formula.salawat),
    PrayerCue(rounds,'s9','Salut à droite',Formula.salam),
    PrayerCue(rounds,'s9b','Salut à gauche',Formula.salam),
  ]);
  return out;
}

class Assisted extends ConsumerStatefulWidget {
  const Assisted({super.key});
  @override
  ConsumerState<Assisted> createState()=>_AssistedState();
}

class _AssistedState extends ConsumerState<Assisted> {
  String name=cycles.keys.first,mode='Texte';
  bool practice=false,playing=false;
  int index=-1,epoch=0;
  String previous = "";
  List<PrayerCue> steps=<PrayerCue>[];
  final texts=<String,String>{};
  Reciter? reader;
  AudioPlayer? audio;
  FlutterTts? voice;
  String? warning;
  bool loading=false;

  Future<void> _load() async {
    if(loading)return;
    setState((){loading=true;warning=null;});
    final dio=ref.read(dioProvider);
    try {
      final verified = <String,String>{};
      for(final s in <int>[1,112]){
        final r=await dio.get<Map<String,dynamic>>('/quran/verses',
          queryParameters:<String,dynamic>{'surah':s,'last':s==1?7:4,'riwaya':'hafs'});
        if(r.data?['available']!=true || r.data?['riwaya']!='hafs' || r.data?['surah']!=s) {
          throw StateError('Passage indisponible');
        }
        for(final v in (r.data!['verses'] as List<dynamic>).cast<Map<String,dynamic>>()){
          final number=v['number'] as int;
          final value=v['text'] as String;
          if(number<1 || number>(s==1?7:4) || value.trim().isEmpty) {
            throw StateError('Référence invalide');
          }
          verified['$s:$number']=value;
        }
      }
      if(verified.length!=11) throw StateError('Texte incomplet');
      texts.addAll(verified);
    } on Object {
      if(mounted) setState(()=>warning='Versets indisponibles. Vérifie la connexion puis réessaie.');
    } finally { if(mounted)setState(()=>loading=false); }
  }

  @override
  void initState(){super.initState();unawaited(_load());}

  Future<void> _stop() async {
    epoch++;
    if(mounted)setState(()=>playing=false);
    await audio?.stop();
    await voice?.stop();
  }

  @override
  void dispose(){
    epoch++;
    unawaited(audio?.dispose());
    unawaited(voice?.stop().then<void>((_) {}));
    super.dispose();
  }

  Future<void> _prepare() async {
    if(playing){await _stop();return;}
    final id=++epoch;
    setState(()=>playing=true);
    try {
      final t=voice??=FlutterTts();
      await t.setLanguage('fr-FR');
      await t.setSpeechRate(0.38);
      await t.awaitSpeakCompletion(true);
      if(!mounted||epoch!=id)return;
      await t.speak('${learnTopic('fr',LearnIds.salat)!.intro} Prépare dans ton cœur l’intention de la prière de $name.');
    } on Object {
      if(mounted && epoch==id)setState(()=>warning='Voix française indisponible.');
    } finally {if(mounted && epoch==id)setState(()=>playing=false);}
  }

  Future<void> _listen() async {
    if(playing){await _stop();return;}
    final id=++epoch;
    final cue=steps[index];
    setState((){playing=true;warning=null;});
    try {
      if(cue.surah!=0){
        reader ??= (await ref.read(mushafRepositoryProvider).reciters('hafs'))
            .firstWhere((r)=>r.perVerse && r.riwaya=='hafs' && r.style!='muallim');
        if(!mounted||epoch!=id)return;
        final player=audio??=AudioPlayer();
        await player.stop();
        if(!mounted||epoch!=id)return;
        await player.setUrl(reader!.verseUrl(cue.surah,cue.verse));
        if(!mounted||epoch!=id)return;
        await player.setSpeed(0.82);
        if(!mounted||epoch!=id)return;
        await player.play();
      } else {
        final t=voice??=FlutterTts();
        if(await t.isLanguageAvailable('ar-SA')!=true)throw StateError('Voix absente');
        await t.setLanguage('ar-SA');
        await t.setSpeechRate(0.35);
        await t.awaitSpeakCompletion(true);
        if(!mounted||epoch!=id)return;
        final result=await t.speak(cue.words.replaceAll('·','،'));
        if(result!=1 && epoch==id)throw StateError('Lecture impossible');
      }
    } on Object {
      if(mounted && epoch==id)setState(()=>warning='Audio indisponible. Vérifie la connexion ou la voix arabe. Le texte reste visible.');
    } finally {if(mounted && epoch==id)setState(()=>playing=false);}
  }

  Future<void> _move(int next) async {
    if(next<0||next>=steps.length)return;
    if(playing) await _stop();
    if(!mounted)return;
    previous = index >= 0 && next == index + 1 ? steps[index].image : "";
    setState((){index=next;warning=null;});
    if(mode!='Texte')await _listen();
  }

  Future<void> _choose(String choice) async {
    final next=steps[index+1];
    if(choice==next.title){await _move(index+1);return;}
    final fix=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(
      title:const Text('Reprenons le mouvement'),
      content:Text('Tu as choisi « $choice ». Après « ${steps[index].title} », la prochaine étape de cet exercice est « ${next.title} ». '
        '${next.title=='Assise finale'?'Les ${cycles[name]} unités sont terminées. Se relever ici ajouterait une unité.':''}'),
      actions:<Widget>[
        TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Réessayer')),
        FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Réparer')),
      ]));
    if(!mounted || fix!=true)return;
    await showDialog<void>(context:context,builder:(c)=>AlertDialog(
      title:Text(next.title),content:SizedBox(height:220,width:230,
        child:Guide3dFrameView(frame:Guide3dFrame(next.image))),
      actions:<Widget>[FilledButton(onPressed:()=>Navigator.pop(c),child:const Text('À moi de refaire'))]));
  }

  @override
  Widget build(BuildContext context){
    final topic=learnTopic('fr',LearnIds.salat)!;
    final count=cycles[name]!;
    final cue=index<0?null:steps[index];
    final last=index==steps.length-1;
    final quiz=cue!=null && practice && !last && steps[index+1].image!=cue.image;
    final options=quiz ? (<String>{steps[index+1].title,'Se relever pour la suite','S’incliner',
      'Assise finale','Deuxième prosternation'}.take(3).toList()..sort()) : <String>[];
    return Scaffold(appBar:AppBar(title:const Text('Prière assistée')),
      body:SafeArea(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:580),
        child:ListView(key:ValueKey<int>(index),padding:const EdgeInsets.all(18),children:<Widget>[
          if(cue==null)...<Widget>[
            Text('Quelle prière apprendre ?',style:Theme.of(context).textTheme.headlineSmall),
            Wrap(spacing:8,children:<Widget>[for(final e in cycles.entries)
              ChoiceChip(label:Text('${e.key} · ${e.value}'),selected:name==e.key,onSelected:(_)=>setState(()=>name=e.key))]),
            Text(topic.sections[2].steps[cycles.keys.toList().indexOf(name)].text),
            const Divider(height:32),
            Wrap(spacing:6,children:<Widget>[for(final m in <String>['Texte','Voix lente','Les deux'])
              ChoiceChip(label:Text(m),selected:mode==m,onSelected:(_)=>setState(()=>mode=m))]),
            SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Exercice pratique'),
              subtitle:const Text('Choisis le prochain geste à l’écran.'),value:practice,onChanged:(v)=>setState(()=>practice=v)),
            Text(topic.intro),
            Text('Prépare dans ton cœur l’intention de la prière de $name.'),
            if(mode!='Texte')OutlinedButton(onPressed:_prepare,
              child:Text(playing?'Arrêter':'Écouter la préparation')),
            const SizedBox(height:12),
            const Text('Entraînement hors prière. Les usages peuvent varier selon l’école. Pour une erreur en prière réelle, demande conseil à ton imam.'),
            const Text('Versets Hafs · Complexe du Roi Fahd via quranenc.com. Voix humaine pour les versets, synthèse vocale pour les autres formules.'),
            if(warning!=null)Text(warning!),
            if(loading)const LinearProgressIndicator()
            else if(texts.length!=11)OutlinedButton(onPressed:_load,child:const Text('Réessayer'))
            else FilledButton(onPressed:(){steps=lesson(count);unawaited(_move(0));},child:const Text('Commencer')),
          ] else ...<Widget>[
            Text('$name · Rak’a ${cue.round} sur $count',textAlign:TextAlign.center),
            LinearProgressIndicator(value:(index+1)/steps.length),
            Container(height:240,color:const Color(0xff0c2331),
              child:_Movement(key:ValueKey<int>(index),current:cue.image,previous:previous)),
            Text(cue.title,style:Theme.of(context).textTheme.titleLarge,textAlign:TextAlign.center),
            if(mode!='Voix lente'||warning!=null)
              Text(cue.surah==0?cue.words:texts['${cue.surah}:${cue.verse}']!,
                textDirection:TextDirection.rtl,textAlign:TextAlign.center,
                style:const TextStyle(fontFamily:'Amiri Quran',fontSize:27,height:1.9)),
            if(warning!=null)Text(warning!),
            if(cue.surah!=0 && reader!=null && mode!='Texte')Text('${reader!.name} · EveryAyah.com'),
            if(mode!='Texte')OutlinedButton(onPressed:_listen,child:Text(playing?'Arrêter':'Réécouter')),
            if(last) FilledButton(onPressed:()async{
              await _stop();if(mounted)setState((){index=-1;warning=null;});
            },child:const Text('Terminer l’exercice'))
            else if(quiz)...<Widget>[
              const Text('Quel geste vient ensuite ?'),
              for(final option in options)OutlinedButton(onPressed:playing?null:()=>_choose(option),child:Text(option)),
            ] else FilledButton(onPressed:playing?null:()=>_move(index+1),child:const Text('J’ai répété · Continuer')),
            TextButton(onPressed:()async{
              if(index>0){await _move(index-1);}else{await _stop();if(mounted)setState(()=>index=-1);}
            },child:Text(index>0?'Étape précédente':'Réglages')),
          ],
        ])))));
  }
}

class _Movement extends StatefulWidget {
  const _Movement({super.key, required this.current, required this.previous});
  final String current, previous;
  @override
  State<_Movement> createState() => _MovementState();
}

class _MovementState extends State<_Movement> {
  VideoPlayerController? controller;
  bool started = false;
  static const frames = <String,String>{
    's1':'01-ouverture', 's2':'02-debout', 's3':'03-inclinaison',
    's4':'02-debout', 's5':'04-prosternation', 's6':'05-assise', 's8':'05-assise',
  };
  static const clips = <String,String>{
    's1-s2':'ouverture', 's2-s3':'inclinaison','s3-s4':'redressement',
    's4-s5':'descente','s5-s6':'assise','s6-s5':'retour','s5-s8':'assise',
  };
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if(started || MediaQuery.disableAnimationsOf(context)) return;
    started = true;
    final name = clips['${widget.previous}-${widget.current}'];
    if(name!=null) unawaited(start(name));
  }

  Future<void> start(String name) async {
    final player = VideoPlayerController.asset('assets/nafar/$name.mp4',
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers:true));
    controller = player;
    try {
      await player.initialize();
      if(!mounted) return;
      await player.setVolume(0);
      if(!mounted) return;
      await player.play();
      if(mounted) setState(() {});
    } on Object {
      if(mounted) {
        setState(()=>controller=null);
        await player.dispose();
      }
    }
  }
  @override
  void dispose(){
    unawaited(controller?.dispose());
    super.dispose();
  }
  @override
  Widget build(BuildContext context){
    final frame = frames[widget.current];
    final player = controller;
    final fallback = Guide3dFrameView(frame: Guide3dFrame(widget.current));
    if(frame==null) return fallback;
    final photo = Image.asset('assets/nafar/$frame.webp', fit:BoxFit.contain,
        errorBuilder:(_,error,trace)=>fallback);
    if(player==null || !player.value.isInitialized || MediaQuery.disableAnimationsOf(context)) return photo;
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable:player,
      builder:(context,value,child){
        if(value.hasError || value.isCompleted) return photo;
        return Center(child:AspectRatio(aspectRatio:value.aspectRatio,child:VideoPlayer(player)));
      });
  }
}
