function tests = test_label_activity_data
% Optional developer tests. Data processing only needs label_activity_data.m.
tests = functiontests(localfunctions);
end

function setup(testCase)
root=string(tempname); mkdir(root);
testCase.TestData.root=root;
copyfile(fullfile(fileparts(fileparts(mfilename('fullpath'))),'label_activity_data.m'),root);
testCase.TestData.visible=get(groot,'DefaultFigureVisible');
set(groot,'DefaultFigureVisible','off');
for subject=[1 30 47]
    for trial=1:5
        rater_ids=[1 30 47];
        names = strings(1,3);
        for r=1:3
            names(r)=string(sprintf('subject%02d_60Hz_trial%02d_rater%02d.kva',subject,trial,rater_ids(r)));
        end
        createTrial(root,subject,trial,names);
    end
end
end

function teardown(testCase)
close all;
set(groot,'DefaultFigureVisible',testCase.TestData.visible);
evalin('base','clear subject* keyframe_times sync_summary;');
rmdir(testCase.TestData.root,'s');
end

function testWorkspaceSchemaAveragesAndNoWrites(testCase)
root=testCase.TestData.root;
mkdir(fullfile(root,'output'));
f=fopen(fullfile(root,'output','existing.txt'),'w'); fprintf(f,'leave unchanged'); fclose(f);
before=snapshot(root);
r=runScript(root);
verifyEqual(testCase,snapshot(root),before);
verifyEqual(testCase,height(r.summary),15);
verifyEqual(testCase,numel(r.names),15);
verifyEqual(testCase,r.figure_count,15);
verifyTrue(testCase,all(r.normal_windows));
verifyTrue(testCase,all(r.summary.status=="success"));
verifyFalse(testCase,any(r.summary.video_verified));
verifyEqual(testCase,height(r.keyframes),465);
verifyEqual(testCase,r.summary.kva_count,3*ones(15,1));
expected=["session_id","sequence","timestamp_unix_s","watch_uptime_s", ...
    "ax_m_s2","ay_m_s2","az_m_s2","gx_deg_s","gy_deg_s","gz_deg_s","activity_id"];
for i=1:height(r.summary)
    row=r.summary(i,:); result=r.tables.(row.workspace_name);
    source=readtable(row.csv_source,TextType='string');
    verifyEqual(testCase,string(result.Properties.VariableNames),expected);
    verifyEqual(testCase,result(:,source.Properties.VariableNames),source(5:end,:));
    verifyEqual(testCase,result.timestamp_unix_s(1),row.peak_unix_s);
    verifyEqual(testCase,result.sequence(1),4);
    verifyEqual(testCase,result.activity_id(2:2:30),[2 1 3 1 4 1 5 1 6 1 7 1 8 1 2]');
    verifyEqual(testCase,result.activity_id(1:2:31),zeros(16,1));
    verifyTrue(testCase,all(ismember(result.activity_id,0:8)));
end
k=r.keyframes(r.keyframes.subject==1 & r.keyframes.trial==1,:);
verifyEqual(testCase,k.mean_video_s(1),0.3,'AbsTol',1e-12);
verifyEqual(testCase,k.mean_timestamp(1),240);
verifyEqual(testCase,k.source_timestamps{1},[120 360 240]);
k=r.keyframes(r.keyframes.subject==47 & r.keyframes.trial==1,:);
verifyEqual(testCase,k.mean_video_s(1),0.3,'AbsTol',1e-12);
verifyEqual(testCase,k.source_count,3*ones(31,1));
verifyEqual(testCase,numel(k.source_files{1}),3);
verifyTrue(testCase,all(ismember(r.names,r.workspace_names)));
verifyEqual(testCase,numel(r.workspace_names),17); % Results plus two summaries only.
end

function testFutureSubjectsTrialsAndVersions(testCase)
root=testCase.TestData.root;
createTrial(root,2,6,["subject02_60Hz_trial06_rater01.kva","subject02_60Hz_trial06_rater30.kva","subject02_60Hz_trial06_rater47.kva"]);
createTrial(root,103,12,"subject103_60Hz_trial12_rater01.kva");
writeKva(fullfile(root,'kva_02','unclear_name.kva'),1:31,20,30);
r=runScript(root);
verifyEqual(testCase,height(r.summary),17);
verifyEqual(testCase,r.figure_count,17);
verifyTrue(testCase,ismember("subject02_trial06",r.names));
verifyTrue(testCase,ismember("subject103_trial12",r.names));
verifyEqual(testCase,r.summary.kva_count(r.summary.subject==2),3);
verifyEqual(testCase,r.summary.kva_count(r.summary.subject==103),1);
end

function testRaterRevisionsAndDuplicates(testCase)
root=testCase.TestData.root;
% 只讀取 rater01 的 v02；原始 v01 保留，不能多算一個人。
writeKva(fullfile(root,'kva_01','subject01_60Hz_trial01_rater01_v02.kva'), ...
    180+(0:30)*150,20,30);
% 無版本與明確 v01 都是版本 1，最高版本重複時不得猜選。
writeKva(fullfile(root,'kva_01','subject01_60Hz_trial02_rater01_v01.kva'), ...
    120+(0:30)*150,20,30);
% 缺少一人時平均現有兩人並警告。
delete(fullfile(root,'kva_01','subject01_60Hz_trial03_rater47.kva'));
r=runScript(root);
verifyEqual(testCase,r.summary.kva_count(1),3);
verifyEqual(testCase,r.summary.rater_ids{1},[1 30 47]);
verifyEqual(testCase,r.summary.rater_versions{1},[2 1 1]);
k=r.keyframes(r.keyframes.subject==1 & r.keyframes.trial==1,:);
verifyEqual(testCase,k.mean_video_s(1),1/3,'AbsTol',1e-12);
verifyTrue(testCase,endsWith(k.source_files{1}(1),'rater01_v02.kva'));
verifyEqual(testCase,r.summary.status(2),"error");
verifyTrue(testCase,contains(r.summary.message(2),'activity:DuplicateVersion'));
verifySize(testCase,r.tables.subject01_trial02,[0 11]);
verifyEqual(testCase,r.summary.status(3),"warning");
verifyEqual(testCase,r.summary.kva_count(3),2);
end

function testAmbiguousMissingAndMalformedInputs(testCase)
root=testCase.TestData.root;
mkdir(fullfile(root,'60Hz_1'));
copyfile(fullfile(root,'60Hz_01','subject01_60Hz_trial01.csv'),fullfile(root,'60Hz_1','subject01_60Hz_trial01.csv'));
delete(fullfile(root,'kva_01','subject01_60Hz_trial02_rater*.kva'));
writeKva(fullfile(root,'kva_01','subject01_60Hz_trial03_rater01.kva'),1:30,20,30);
writeKva(fullfile(root,'kva_01','subject01_60Hz_trial04_rater01.kva'),ones(31,1),20,30);
writeKva(fullfile(root,'kva_01','subject01_60Hz_trial05_rater01.kva'),1:31,0,30);
r=runScript(root);
rows=r.summary(r.summary.subject==1,:);
verifyTrue(testCase,all(rows.status=="error"));
verifyTrue(testCase,contains(rows.message(1),'activity:DuplicateCSV'));
verifyTrue(testCase,contains(rows.message(2),'activity:MissingKVA'));
verifyTrue(testCase,contains(rows.message(3),'activity:KeyframeCount'));
verifyTrue(testCase,contains(rows.message(4),'activity:KVATiming'));
verifyTrue(testCase,contains(rows.message(5),'activity:KVATiming'));
verifyEqual(testCase,r.figure_count,10);
for name=rows.workspace_name'
    verifySize(testCase,r.tables.(name),[0 11]);
end
verifyEqual(testCase,height(r.keyframes),310);
end

function testDetectorRulesAndCadence(testCase)
root=testCase.TestData.root;
for trial=6:13
    createTrial(root,2,trial,string(sprintf('subject02_60Hz_trial%02d_rater01.kva',trial)));
end
t=(0:.01:12)'; z=10*ones(size(t));
z(71)=12; z(101:106)=14; z(201)=50;
writeSignal(root,6,t,z); % First threshold-inclusive plateau; larger later peak.
writeSignal(root,7,t,10*ones(size(t))); % No qualifying peak.
writeSignal(root,8,(0:.3:12)',10*ones(41,1)); % Only two baseline samples.
z=10*ones(size(t)); z(1:51)=linspace(8,12,51); z(101)=15; z(201)=25;
writeSignal(root,9,t,z); % Robust noise threshold rejects the earlier peak.
z=10*ones(size(t)); z(76:126)=14; z(101)=16; z(201)=18;
writeSignal(root,10,t,z); % Local prominence too small at the earlier peak.
tSlow=(0:.1:12)'; z=10*ones(size(tSlow)); z(11)=15;
writeSignal(root,11,tSlow,z);
z=10*ones(size(t)); z(1101)=30; writeSignal(root,12,t,z); % Beyond search bound.
tShort=(0:.01:1)'; z=10*ones(size(tShort)); z(91)=30;
writeSignal(root,13,tShort,z); % No full right neighborhood.
r=runScript(root);
rows=r.summary(r.summary.subject==2,:);
verifyEqual(testCase,rows.peak_row([1 4 5 6]),[101;201;201;11]);
verifyTrue(testCase,all(rows.status([2 3 7 8])=="error"));
verifyTrue(testCase,contains(rows.message(2),'activity:NoSyncPeak'));
verifyTrue(testCase,contains(rows.message(3),'activity:SyncBaseline'));
verifyTrue(testCase,contains(rows.message(7),'activity:NoSyncPeak'));
verifyTrue(testCase,contains(rows.message(8),'activity:NoSyncPeak'));
verifyEqual(testCase,rows.threshold_m_s2(1),14);
verifyGreaterThan(testCase,rows.threshold_m_s2(4),15);
end

function testSensorValidationCoverageAndRerun(testCase)
root=testCase.TestData.root;
p=fullfile(root,'60Hz_01','subject01_60Hz_trial01.csv');
s=readtable(p,TextType='string'); s.timestamp_unix_s(3)=s.timestamp_unix_s(2); writePrecise(s,p);
p=fullfile(root,'60Hz_01','subject01_60Hz_trial02.csv');
s=readtable(p,TextType='string'); s.ax_m_s2(3)=NaN; writePrecise(s,p);
p=fullfile(root,'60Hz_01','subject01_60Hz_trial03.csv');
s=readtable(p,TextType='string'); writePrecise(s(1:15,:),p);
r=runScript(root);
verifyTrue(testCase,contains(r.summary.message(1),'activity:SensorOrder'));
verifyTrue(testCase,contains(r.summary.message(2),'activity:InvalidSensor'));
verifyEqual(testCase,r.summary.status(3),"warning");
verifySize(testCase,r.tables.subject01_trial03,[11 11]);
firstFigureCount=r.figure_count;
delete(fullfile(root,'60Hz_01','subject01_60Hz_trial05.csv'));
r=runScript(root);
verifyEqual(testCase,height(r.summary),14);
verifyFalse(testCase,ismember("subject01_trial05",r.workspace_names));
verifyEqual(testCase,r.figure_count,firstFigureCount-1); % Old figures closed on Run.
end

function result=runScript(root)
% Run exactly the same script in base Workspace, with hidden figures for tests.
evalin('base',sprintf('run(''%s'');',fullfile(root,'label_activity_data.m')));
result.summary=evalin('base','sync_summary');
result.keyframes=evalin('base','keyframe_times');
result.names=result.summary.workspace_name;
result.workspace_names=string(evalin('base','who'));
result.tables=struct();
for name=result.names'
    result.tables.(name)=evalin('base',char(name));
end
figures=findall(groot,'Type','figure');
result.figure_count=numel(figures);
result.normal_windows=arrayfun(@(f) strcmp(get(f,'WindowStyle'),'normal'),figures);
end

function createTrial(root,subject,trial,names)
csvFolder=fullfile(root,sprintf('60Hz_%02d',subject));
kvaFolder=fullfile(root,sprintf('kva_%02d',subject));
if ~isfolder(csvFolder), mkdir(csvFolder); end
if ~isfolder(kvaFolder), mkdir(kvaFolder); end
n=60;
s=table(repmat(string(sprintf('session-%d-%d',subject,trial)),n,1),(0:n-1)', ...
    1700000000.000003+(0:n-1)'/4,100+(0:n-1)'/4, ...
    zeros(n,1),zeros(n,1),9.8*ones(n,1),zeros(n,1),zeros(n,1),zeros(n,1), ...
    'VariableNames',{'session_id','sequence','timestamp_unix_s','watch_uptime_s', ...
    'ax_m_s2','ay_m_s2','az_m_s2','gx_deg_s','gy_deg_s','gz_deg_s'});
s.ax_m_s2(5)=30; s.ax_m_s2(50)=100;
s.ay_m_s2(10)=0.12345678901234567;
writePrecise(s,fullfile(csvFolder,sprintf('subject%02d_60Hz_trial%02d.csv',subject,trial)));
for i=1:numel(names)
    raw=120+(0:30)'*150+60*(i-1);
    scale=1;
    if i==2, scale=2; end
    writeKva(fullfile(kvaFolder,names(i)),flipud(raw*scale),20*scale,30);
end
end

function writeSignal(root,trial,t,z)
n=numel(t);
s=table(repmat("peak-test",n,1),(0:n-1)',t,100+t,zeros(n,1),zeros(n,1),z, ...
    zeros(n,1),zeros(n,1),zeros(n,1),'VariableNames', ...
    {'session_id','sequence','timestamp_unix_s','watch_uptime_s','ax_m_s2','ay_m_s2', ...
    'az_m_s2','gx_deg_s','gy_deg_s','gz_deg_s'});
writePrecise(s,fullfile(root,'60Hz_02',sprintf('subject02_60Hz_trial%02d.csv',trial)));
end

function writePrecise(data,path)
for name=string(data.Properties.VariableNames)
    if isa(data.(name),'double'), data.(name)=compose("%.17g",data.(name)); end
end
writetable(data,path);
end

function writeKva(path,timestamps,step,fps)
f=fopen(path,'w'); cleanup=onCleanup(@() fclose(f));
fprintf(f,'<KinoveaVideoAnalysis><AverageTimeStampsPerFrame>%.17g</AverageTimeStampsPerFrame>',step);
fprintf(f,'<VideoFramerate>%.17g</VideoFramerate><Keyframes>',fps);
for tick=timestamps(:)'
    fprintf(f,'<Keyframe><Timestamp>%.17g</Timestamp><Name>IGNORE</Name><Comment>WRONG</Comment></Keyframe>',tick);
end
fprintf(f,'</Keyframes></KinoveaVideoAnalysis>');
end

function listing=snapshot(root)
files=dir(fullfile(root,'**','*')); files=files(~[files.isdir]);
listing=sortrows(table(string({files.folder})',string({files.name})',[files.bytes]',[files.datenum]', ...
    'VariableNames',{'folder','name','bytes','modified'}),{'folder','name'});
end
