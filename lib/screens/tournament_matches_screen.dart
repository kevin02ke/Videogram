import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class TournamentMatchesScreen extends StatefulWidget {
  const TournamentMatchesScreen({super.key, required this.tournament});
  final Map<String, dynamic> tournament;
  @override
  State<TournamentMatchesScreen> createState() => _TournamentMatchesScreenState();
}

class _TournamentMatchesScreenState extends State<TournamentMatchesScreen> with SingleTickerProviderStateMixin {
  final db = Supabase.instance.client;
  late final TabController tabs;
  bool loading = true;
  bool generating = false;
  String? error;
  List<Map<String,dynamic>> matches = [];
  List<Map<String,dynamic>> standings = [];

  String get tournamentId => widget.tournament['id'].toString();
  @override void initState(){super.initState();tabs=TabController(length:2,vsync:this);load();}
  @override void dispose(){tabs.dispose();super.dispose();}

  Future<void> load() async {
    setState(()=>loading=true);
    try {
      final m=await db.from('tournament_matches').select().eq('tournament_id',tournamentId).order('round_number').order('match_number');
      final s=await db.from('tournament_standings').select().eq('tournament_id',tournamentId).order('rank_position');
      if(mounted)setState(()=>matches=List<Map<String,dynamic>>.from(m)..toList());
      if(mounted)setState(()=>standings=List<Map<String,dynamic>>.from(s));
      error=null;
    }catch(_){if(mounted)setState(()=>error='Fixtures are not available yet, or you do not have access.');}
    finally{if(mounted)setState(()=>loading=false);}
  }

  Future<void> generateFixtures() async {
    if(generating)return;
    setState(()=>generating=true);
    try {
      final registrations=await db.from('tournament_registrations').select('player_uid,username,status').eq('tournament_id',tournamentId).eq('status','approved').order('registered_at');
      final players=List<Map<String,dynamic>>.from(registrations);
      if(players.length<2)throw Exception('At least two approved players are needed.');
      if(matches.isNotEmpty)throw Exception('Fixtures already exist. Contact staff to reset them.');
      final rows=<Map<String,dynamic>>[];
      final format=widget.tournament['format']?.toString()??'knockout';
      if(format=='round_robin'){
        final rotation=List<Map<String,dynamic>>.from(players);
        if(rotation.length.isOdd)rotation.add({'player_uid':null,'username':'BYE'});
        final n=rotation.length;
        for(var round=1;round<n;round++){
          for(var i=0;i<n~/2;i++){
            final a=rotation[i],b=rotation[n-1-i];
            if(a['player_uid']==null||b['player_uid']==null)continue;
            rows.add(_matchRow(round,rows.length+1,a,b));
          }
          final fixed=rotation.first; final rest=rotation.sublist(1);rest.insert(0,rest.removeLast());
          rotation..clear()..add(fixed)..addAll(rest);
        }
      }else{
        final roundPlayers=List<Map<String,dynamic>>.from(players);
        if(roundPlayers.length.isOdd)roundPlayers.add({'player_uid':null,'username':'BYE'});
        for(var i=0;i<roundPlayers.length~/2;i++){
          final a=roundPlayers[i*2],b=roundPlayers[i*2+1];
          final row = _matchRow(1,rows.length+1,a,b);
          if(a['player_uid']==null||b['player_uid']==null){
            // Automatically advance the participant who received a first-round BYE.
            row['status']='completed';
            row['winner_uid']=a['player_uid']??b['player_uid'];
            row['player_a_score']=null;
            row['player_b_score']=null;
            row['result_confirmed_at']=DateTime.now().toUtc().toIso8601String();
          }
          rows.add(row);
        }
      }
      if(rows.isEmpty)throw Exception('Could not make fixtures for these participants.');
      await db.from('tournament_matches').insert(rows);
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Fixtures generated.')));
      await load();
    }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString().replaceFirst('Exception: ','').replaceFirst('PostgrestException: ',''))));}
    finally{if(mounted)setState(()=>generating=false);}
  }

  Map<String,dynamic> _matchRow(int round,int number,Map<String,dynamic>a,Map<String,dynamic>b)=>{
    'id':'match_${tournamentId}_${round}_${number}',
    'tournament_id':tournamentId,'round_number':round,'match_number':number,
    'player_a_uid':a['player_uid'],'player_b_uid':b['player_uid'],
    'player_a_username':a['username']?.toString()??'Player A',
    'player_b_username':b['username']?.toString()??'Player B',
    'status':'scheduled'
  };

  Future<void> report(Map<String,dynamic> m) async {
    final uid=db.auth.currentUser?.id;
    if(uid==null)return;
    final isParticipant=m['player_a_uid']==uid||m['player_b_uid']==uid;
    if(!isParticipant){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Only players assigned to this match can submit a result.')));return;}
    final a=TextEditingController();final b=TextEditingController();final note=TextEditingController();
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Submit match result'),
      content:Column(mainAxisSize:MainAxisSize.min,children:[
        Text('${m['player_a_username']} vs ${m['player_b_username']}'),
        TextField(controller:a,keyboardType:TextInputType.number,decoration:InputDecoration(labelText:'${m['player_a_username']} score')),
        TextField(controller:b,keyboardType:TextInputType.number,decoration:InputDecoration(labelText:'${m['player_b_username']} score')),
        TextField(controller:note,maxLines:2,decoration:const InputDecoration(labelText:'Note / evidence reference (optional)')),
        const SizedBox(height:8),const Text('Results are pending staff review before standings update.',style:TextStyle(color:Colors.white60,fontSize:12))
      ]),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Submit'))]));
    if(ok!=true){a.dispose();b.dispose();note.dispose();return;}
    final sa=int.tryParse(a.text.trim()),sb=int.tryParse(b.text.trim());
    try{
      if(sa==null||sb==null||sa<0||sb<0||sa>99||sb>99)throw Exception('Scores must be numbers between 0 and 99.');
      await db.from('tournament_result_reports').insert({
        'id':'report_${m['id']}_${uid}_${DateTime.now().millisecondsSinceEpoch}',
        'tournament_id':tournamentId,'match_id':m['id'],'reporter_uid':uid,
        'player_a_score':sa,'player_b_score':sb,'note':note.text.trim(),'status':'pending'
      });
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Result sent to staff for review.')));
      await load();
    }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString().replaceFirst('Exception: ','').replaceFirst('PostgrestException: ',''))));}
    a.dispose();b.dispose();note.dispose();
  }

  @override Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:Text(widget.tournament['title']?.toString()??'Tournament'),actions:[IconButton(onPressed:load,icon:const Icon(Icons.refresh))],bottom:TabBar(controller:tabs,tabs:const[Tab(text:'Fixtures'),Tab(text:'Standings')])),
    floatingActionButton:matches.isEmpty?FloatingActionButton.extended(onPressed:generating?null:generateFixtures,icon:generating?const SizedBox(width:18,height:18,child:CircularProgressIndicator(strokeWidth:2)):const Icon(Icons.auto_awesome),label:Text(generating?'Generating…':'Generate fixtures')):null,
    body:loading?const Center(child:CircularProgressIndicator()):error!=null?Center(child:Text(error!)):TabBarView(controller:tabs,children:[
      matches.isEmpty?const Center(child:Text('Fixtures have not been generated yet.')):RefreshIndicator(onRefresh:load,child:ListView.separated(padding:const EdgeInsets.all(14),itemCount:matches.length,separatorBuilder:(_,__)=>const SizedBox(height:8),itemBuilder:(ctx,i){
        final m=matches[i];final status=m['status']?.toString()??'scheduled';final mine=m['player_a_uid']==db.auth.currentUser?.id||m['player_b_uid']==db.auth.currentUser?.id;
        return Card(child:ListTile(
          leading:CircleAvatar(child:Text('R${m['round_number']}')),
          title:Text('${m['player_a_username']}  ${m['player_a_score']??'–'} : ${m['player_b_score']??'–'}  ${m['player_b_username']}',style:const TextStyle(fontWeight:FontWeight.w700)),
          subtitle:Text('Match ${m['match_number']} · ${status.toUpperCase()}'),
          trailing:mine&&status!='completed'?IconButton(icon:const Icon(Icons.scoreboard_rounded,color:Color(0xFFFF3158)),onPressed:()=>report(m)):null
        ));
      })),
      standings.isEmpty?const Center(child:Text('Standings will appear after results are approved.')):RefreshIndicator(onRefresh:load,child:ListView.separated(padding:const EdgeInsets.all(14),itemCount:standings.length,separatorBuilder:(_,__)=>const Divider(),itemBuilder:(ctx,i){final s=standings[i];return ListTile(leading:CircleAvatar(child:Text('${s['rank_position']}')),title:Text('@${s['username']}',style:const TextStyle(fontWeight:FontWeight.w800)),subtitle:Text('Played ${s['played']} · W ${s['wins']} · D ${s['draws']} · L ${s['losses']} · GD ${s['goal_difference']}'),trailing:Text('${s['points']} pts',style:const TextStyle(fontWeight:FontWeight.w900,color:Color(0xFFFF3158))));}))
    ])
  );
}
