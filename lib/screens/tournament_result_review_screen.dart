import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class TournamentResultReviewScreen extends StatefulWidget {
  const TournamentResultReviewScreen({super.key});
  @override State<TournamentResultReviewScreen> createState()=>_TournamentResultReviewScreenState();
}
class _TournamentResultReviewScreenState extends State<TournamentResultReviewScreen>{
  final db=Supabase.instance.client;
  bool loading=true,busy=false;
  String? error;
  List<Map<String,dynamic>> reports=[];
  @override void initState(){super.initState();load();}
  Future<void> load()async{
    setState(()=>loading=true);
    try{
      final rows=await db.from('tournament_result_reports').select().eq('status','pending').order('created_at');
      final enriched=<Map<String,dynamic>>[];
      for(final raw in List<Map<String,dynamic>>.from(rows)){
        final match=await db.from('tournament_matches').select().eq('id',raw['match_id']).maybeSingle();
        final tournament=await db.from('tournaments').select('title').eq('id',raw['tournament_id']).maybeSingle();
        enriched.add({...raw,'match':match??{},'tournament':tournament??{}});
      }
      if(mounted)setState(()=>reports=enriched);
      error=null;
    }catch(_){if(mounted)setState(()=>error='Staff tournament permission required to open the result queue.');}
    finally{if(mounted)setState(()=>loading=false);}
  }

  Future<void> decide(Map<String,dynamic> report,String decision)async{
    if(busy)return;
    final noteController=TextEditingController();
    final accepted=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(decision=='approved'?'Approve result':decision=='disputed'?'Mark as disputed':'Reject result'),
      content:TextField(controller:noteController,maxLines:3,decoration:const InputDecoration(labelText:'Staff review note (optional)')),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Confirm'))]));
    if(accepted!=true){noteController.dispose();return;}
    setState(()=>busy=true);
    try{
      final uid=db.auth.currentUser?.id;
      final note=noteController.text.trim();
      await db.from('tournament_result_reports').update({'status':decision,'reviewed_by_uid':uid,'review_note':note,'reviewed_at':DateTime.now().toUtc().toIso8601String()}).eq('id',report['id']);
      if(decision=='approved'){
        final m=Map<String,dynamic>.from(report['match']??{});
        final sa=(report['player_a_score'] as num).toInt(),sb=(report['player_b_score'] as num).toInt();
        final a=m['player_a_uid'],b=m['player_b_uid'];
        final winner=sa>sb?a:sb>sa?b:null;
        await db.from('tournament_matches').update({'player_a_score':sa,'player_b_score':sb,'winner_uid':winner,'status':'completed','result_confirmed_at':DateTime.now().toUtc().toIso8601String()}).eq('id',report['match_id']);
        await advanceKnockoutRound(report['tournament_id'].toString(), (m['round_number'] as num?)?.toInt() ?? 1);
        await recalculate(report['tournament_id'].toString());
      }else if(decision=='disputed'){
        await db.from('tournament_matches').update({'status':'disputed'}).eq('id',report['match_id']);
      }
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(decision=='approved'?'Result approved; match and standings updated.':decision=='disputed'?'Result escalated for dispute review.':'Result rejected.')));
      await load();
    }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Review failed: ${e.toString().replaceFirst('Exception: ','')}')));}
    finally{noteController.dispose();if(mounted)setState(()=>busy=false);}
  }

  Future<void> advanceKnockoutRound(String tournamentId,int completedRound)async{
    final tournament=await db.from('tournaments').select('format').eq('id',tournamentId).maybeSingle();
    if(tournament?['format']!='knockout')return;
    final raw=await db.from('tournament_matches')
      .select('id,match_number,status,winner_uid,player_a_uid,player_b_uid,player_a_username,player_b_username')
      .eq('tournament_id',tournamentId).eq('round_number',completedRound).order('match_number');
    final roundMatches=List<Map<String,dynamic>>.from(raw);
    if(roundMatches.isEmpty||roundMatches.any((match)=>match['status']!='completed'))return;
    final winners=<Map<String,dynamic>>[];
    for(final match in roundMatches){
      final uid=match['winner_uid']?.toString();
      if(uid==null||uid.isEmpty)return;
      final username=uid==match['player_a_uid']?.toString()
        ?match['player_a_username']?.toString()??'Player'
        :match['player_b_username']?.toString()??'Player';
      winners.add({'uid':uid,'username':username});
    }
    // One winner means the final has already completed; otherwise make the next round.
    if(winners.length<=1)return;
    final nextRound=completedRound+1;
    final existing=await db.from('tournament_matches').select('id')
      .eq('tournament_id',tournamentId).eq('round_number',nextRound);
    if((existing as List).isNotEmpty)return;
    final rows=<Map<String,dynamic>>[];
    for(var i=0;i<winners.length;i+=2){
      final playerA=winners[i];
      final playerB=i+1<winners.length?winners[i+1]:null;
      final isBye=playerB==null;
      rows.add({
        'id':'match_${tournamentId}_${nextRound}_${rows.length+1}',
        'tournament_id':tournamentId,'round_number':nextRound,'match_number':rows.length+1,
        'player_a_uid':playerA['uid'],'player_b_uid':playerB?['uid'],
        'player_a_username':playerA['username'],'player_b_username':playerB?['username']??'BYE',
        'status':isBye?'completed':'scheduled','winner_uid':isBye?playerA['uid']:null,
        'player_a_score':null,'player_b_score':null,
        'result_confirmed_at':isBye?DateTime.now().toUtc().toIso8601String():null,
      });
    }
    try{
      await db.from('tournament_matches').insert(rows);
    }on PostgrestException catch(error){
      // A concurrent staff approval may have created this round already.
      if(error.code!='23505')rethrow;
    }
  }

  Future<void> recalculate(String tournamentId)async{
    final matches=await db.from('tournament_matches').select().eq('tournament_id',tournamentId).eq('status','completed');
    final stats=<String,Map<String,dynamic>>{};
    void ensure(String? uid,String? username){if(uid==null)return;stats.putIfAbsent(uid,()=>{'player_uid':uid,'username':username??'Player','played':0,'wins':0,'draws':0,'losses':0,'points':0,'goals_for':0,'goals_against':0});}
    for(final raw in List<Map<String,dynamic>>.from(matches)){
      final m=raw;final a=m['player_a_uid']?.toString(),b=m['player_b_uid']?.toString();if(a==null||b==null)continue;
      final sa=(m['player_a_score'] as num?)?.toInt()??0,sb=(m['player_b_score'] as num?)?.toInt()??0;
      ensure(a,m['player_a_username']?.toString());ensure(b,m['player_b_username']?.toString());
      final x=stats[a]!,y=stats[b]!;
      x['played']++;y['played']++;x['goals_for']+=sa;x['goals_against']+=sb;y['goals_for']+=sb;y['goals_against']+=sa;
      if(sa>sb){x['wins']++;x['points']+=3;y['losses']++;}else if(sb>sa){y['wins']++;y['points']+=3;x['losses']++;}else{x['draws']++;y['draws']++;x['points']++;y['points']++;}
    }
    final ranked=stats.values.toList();
    for(final s in ranked){s['goal_difference']=s['goals_for']-s['goals_against'];}
    ranked.sort((x,y){final c=(y['points'] as int).compareTo(x['points'] as int);if(c!=0)return c;final gd=(y['goal_difference'] as int).compareTo(x['goal_difference'] as int);if(gd!=0)return gd;final gf=(y['goals_for'] as int).compareTo(x['goals_for'] as int);if(gf!=0)return gf;return (y['wins'] as int).compareTo(x['wins'] as int);});
    final existing=await db.from('tournament_standings').select('id,player_uid').eq('tournament_id',tournamentId);
    final ids={for(final r in List<Map<String,dynamic>>.from(existing))r['player_uid'].toString():r['id'].toString()};
    for(var i=0;i<ranked.length;i++){
      final s=ranked[i];final player=s['player_uid'].toString();final values={...s,'tournament_id':tournamentId,'rank_position':i+1,'updated_at':DateTime.now().toUtc().toIso8601String()};
      final old=ids[player];
      if(old!=null){await db.from('tournament_standings').update(values).eq('id',old);}else{await db.from('tournament_standings').insert({'id':'standing_${tournamentId}_${player}',...values});}
    }
  }

  @override Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Tournament result review'),actions:[IconButton(onPressed:load,icon:const Icon(Icons.refresh))]),
    body:loading?const Center(child:CircularProgressIndicator()):error!=null?Center(child:Padding(padding:const EdgeInsets.all(24),child:Text(error!,textAlign:TextAlign.center))):reports.isEmpty?const Center(child:Text('No pending result reports.')):RefreshIndicator(onRefresh:load,child:ListView.separated(padding:const EdgeInsets.all(14),itemCount:reports.length,separatorBuilder:(_,__)=>const SizedBox(height:10),itemBuilder:(ctx,i){
      final r=reports[i],m=Map<String,dynamic>.from(r['match']??{}),t=Map<String,dynamic>.from(r['tournament']??{});
      return Card(child:Padding(padding:const EdgeInsets.all(15),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(t['title']?.toString()??'Tournament',style:const TextStyle(color:Color(0xFFFF7890),fontWeight:FontWeight.w800)),
        const SizedBox(height:8),Text('${m['player_a_username']??'Player A'}  ${r['player_a_score']} : ${r['player_b_score']}  ${m['player_b_username']??'Player B'}',style:const TextStyle(fontSize:18,fontWeight:FontWeight.w900)),
        if((r['note']??'').toString().trim().isNotEmpty)...[const SizedBox(height:6),Text('Report note: ${r['note']}')],
        if((r['evidence_url']??'').toString().trim().isNotEmpty)...[const SizedBox(height:4),Text('Evidence: ${r['evidence_url']}')],
        const SizedBox(height:12),Wrap(spacing:8,runSpacing:8,children:[
          FilledButton.icon(onPressed:busy?null:()=>decide(r,'approved'),icon:const Icon(Icons.check_circle_outline),label:const Text('Approve')),
          OutlinedButton.icon(onPressed:busy?null:()=>decide(r,'rejected'),icon:const Icon(Icons.close_rounded),label:const Text('Reject')),
          OutlinedButton.icon(onPressed:busy?null:()=>decide(r,'disputed'),icon:const Icon(Icons.gavel_rounded),label:const Text('Dispute')),
        ])
      ])));
    }))
  );
}
