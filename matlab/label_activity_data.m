%% 1. 清理環境，設定資料位置（第 9 章、PAMAP2.m 的 script 寫法）
% 先 Run 本檔，再 Run train_activity.m。結果只留在 Workspace，不寫檔。
% 第 9 章：逐樣本標籤與受試者分組；第 8 章：三軸合成加速度。
% 第 7 章：前處理與 Ground Truth 分工、figure/plot。
% 三支程式分工：本檔只產生 11 欄原始 table、keyframe_times、sync_summary；
% train_activity.m / train_activity_holdout.m 再參考 FallAllD.m 的八統計、
% humanActivityRecognitionUsingSmartphones.m 的模型比較；不在本檔加入特徵。
clc;
clear;
close all;

data_root = string(fileparts(mfilename('fullpath')));
PeakSearchSeconds = 10;
MinPeakRise = 4;
MinPeakProminence = 3;
NoiseMultiplier = 6;

%% 2. 尋找 CSV 與 KVA：只使用目前的 subject/trial/rater 命名
csv_files = findFiles(data_root,"csv");
kva_files = findFiles(data_root,"kva");
trials = unique(csv_files(:,{'subject','trial'}),'rows','sorted');
keyframe_times = emptyKeyframes();
sync_summary = newSummary(0,0,""); sync_summary = sync_summary([],:);

%% 3. 每次試驗分開處理，不合併不同試驗的時間軸
for i = 1:height(trials)
    subject = trials.subject(i);
    trial = trials.trial(i);
    table_name = string(sprintf('subject%02d_trial%02d',subject,trial));
    summary = newSummary(subject,trial,table_name);
    try
        csv = csv_files(csv_files.subject==subject & csv_files.trial==trial,:);
        if height(csv)~=1
            error('activity:DuplicateCSV','此試驗須有一份 CSV，目前找到 %d 份。',height(csv));
        end
        data = readSensor(csv.path(1));
        summary.csv_source = csv.path(1);
        summary.session_id = data.session_id(1);
        summary.input_rows = height(data);

        %% 4. 同一標註者只取最高版本，再將不同人的標註等權平均
        annotations = kva_files(kva_files.subject==subject & kva_files.trial==trial,:);
        if isempty(annotations), error('activity:MissingKVA','找不到此試驗的 KVA。'); end
        raters = unique(annotations.rater);
        selected = annotations([],:);
        for r = 1:length(raters)
            person = annotations(annotations.rater==raters(r),:);
            newest = person(person.version==max(person.version),:);
            if height(newest)~=1
                error('activity:DuplicateVersion','標註者 %d 的最高版本不只一份。',raters(r));
            end
            selected = [selected;newest]; %#ok<AGROW>
        end
        summary.kva_count = height(selected);
        summary.rater_ids = {selected.rater'};
        summary.rater_versions = {selected.version'};
        boundaries = averageKeyframes(selected,subject,trial);

        %% 5. 第一個合格加速度峰對齊 KVA 第一個時間點
        [peak,metrics] = detect_sync_peak(data,PeakSearchSeconds=PeakSearchSeconds, ...
            MinPeakRise=MinPeakRise,MinPeakProminence=MinPeakProminence,NoiseMultiplier=NoiseMultiplier);
        summary.peak_row = peak.row;
        summary.peak_unix_s = data.timestamp_unix_s(peak.row);
        summary.peak_elapsed_s = summary.peak_unix_s-data.timestamp_unix_s(1);
        summary.removed_rows = peak.row-1;
        summary.baseline_m_s2 = metrics.baseline_m_s2;
        summary.noise_scale_m_s2 = metrics.noise_scale_m_s2;
        summary.threshold_m_s2 = metrics.threshold_m_s2;
        summary.peak_m_s2 = metrics.peak_m_s2;
        summary.prominence_m_s2 = metrics.prominence_m_s2;
        boundaries.aligned_unix_s = summary.peak_unix_s+boundaries.relative_s;

        %% 6. 保留峰值當筆及之後資料；第 11 欄 activity_id，空檔為 0
        labelled_data = data(peak.row:end,:);
        labelled_data.activity_id = zeros(height(labelled_data),1);
        for k = 2:2:31
            interval = labelled_data.timestamp_unix_s>=boundaries.aligned_unix_s(k) & ...
                labelled_data.timestamp_unix_s<boundaries.aligned_unix_s(k+1);
            labelled_data.activity_id(interval) = boundaries.activity_id(k);
        end
        summary.output_rows = height(labelled_data);
        summary.status = "success";
        summary.message = "自動候選峰，尚未與影片確認同步。";
        if length(raters)<3
            summary.status = "warning";
            summary.message = summary.message+" 少於三位標註者，平均現有來源。";
        end
        outside = boundaries.aligned_unix_s(2:end)>labelled_data.timestamp_unix_s(end) | ...
            boundaries.aligned_unix_s(2:end)<labelled_data.timestamp_unix_s(1);
        if any(outside)
            summary.status = "warning";
            summary.message = summary.message+string(sprintf(' %d 個活動邊界超出感測範圍。',sum(outside)));
        end
        keyframe_times = [keyframe_times;boundaries]; %#ok<AGROW>

        %% 7. 每次試驗開一個 Figure，不存 PNG
        elapsed = data.timestamp_unix_s-data.timestamp_unix_s(1);
        acceleration = sqrt(data.ax_m_s2.^2+data.ay_m_s2.^2+data.az_m_s2.^2);
        figure('Name',char(table_name),'NumberTitle','off','WindowStyle','normal');
        plot(elapsed,acceleration); hold on;
        yline(metrics.threshold_m_s2,'--');
        xline(elapsed(peak.row),'r-');
        plot(elapsed(peak.row),acceleration(peak.row),'ro');
        xlim([0 max(.001,min(elapsed(end),PeakSearchSeconds))]); grid on;
        xlabel('Seconds since first CSV sample'); ylabel('Acceleration (m/s^2)');
        title({char(table_name),'Automatic candidate; video synchronization unverified'},'Interpreter','none');
        legend('Acceleration magnitude','Threshold','Sync candidate','Selected sample');
    catch exception
        labelled_data = emptyTrial();
        summary.output_rows = 0;
        summary.status = "error";
        summary.message = string(exception.identifier)+": "+string(exception.message);
    end
    % 和 PAMAP2.m 一樣建立不同名稱；名稱只由已解析的數字產生。
    eval(char(table_name+" = labelled_data;"));
    sync_summary = [sync_summary;summary]; %#ok<AGROW>
    fprintf('%s: %s — %s\n',table_name,summary.status,summary.message);
end
% 只留下需要查看或交給 training 的結果。
clearvars -except subject*_trial* keyframe_times sync_summary;

%% 下列小函式只處理讀檔與找峰，主流程都在上面的 for 迴圈
function files = findFiles(root,type)
files = table('Size',[0 5],'VariableTypes',{'double','double','double','double','string'}, ...
    'VariableNames',{'subject','trial','rater','version','path'});
if type=="csv"
    candidates = dir(fullfile(root,'60Hz_*','*.csv'));
    pattern = '^subject(\d+)_60Hz_trial(\d+)\.csv$';
    prefix = '60Hz_';
else
    candidates = dir(fullfile(root,'kva_*','*.kva'));
    pattern = '^subject(\d+)_60Hz_trial(\d+)_rater(\d+)(?:_v(\d+))?\.kva$';
    prefix = 'kva_';
end
for f = candidates'
    match = regexp(f.name,pattern,'tokens','once');
    [~,folder] = fileparts(f.folder);
    folderId = regexp(folder,['^',prefix,'(\d+)$'],'tokens','once');
    if isempty(match) || isempty(folderId)
        warning('activity:UnknownFilename','忽略不符合目前命名的檔案：%s',f.name); continue
    end
    subject = str2double(match{1}); trial = str2double(match{2});
    rater = NaN; version = 1;
    if type=="kva"
        rater = str2double(match{3});
        revision = regexp(f.name,'_v(\d+)\.kva$','tokens','once');
        if ~isempty(revision), version=str2double(revision{1}); end
    end
    ids = [subject trial version];
    if type=="kva", ids=[ids rater]; end %#ok<AGROW>
    if subject~=str2double(folderId{1}) || any(~isfinite(ids)) || any(ids<1) || any(ids>flintmax)
        warning('activity:UnknownFilename','資料夾與檔名編號不符：%s',f.name); continue
    end
    files = [files;table(subject,trial,rater,version,string(fullfile(f.folder,f.name)), ...
        'VariableNames',files.Properties.VariableNames)]; %#ok<AGROW>
end
files = sortrows(files,{'subject','trial','rater','version','path'});
end

function boundaries = averageKeyframes(files,subject,trial)
ticks = zeros(31,height(files)); seconds = ticks;
for r=1:height(files)
    xml = xmlread(char(files.path(r)));
    frames = xml.getElementsByTagName('Keyframe');
    if frames.getLength~=31
        error('activity:KeyframeCount','每份 KVA 須有 31 個時間點：%s',files.path(r));
    end
    for k=1:31, ticks(k,r)=xmlNumber(frames.item(k-1),'Timestamp'); end
    ticks(:,r)=sort(ticks(:,r));
    scale=xmlNumber(xml,'AverageTimeStampsPerFrame')*xmlNumber(xml,'VideoFramerate');
    if ~isfinite(scale) || scale<=0 || any(~isfinite(ticks(:,r))) || ...
            any(ticks(:,r)<0) || any(diff(ticks(:,r))<=0)
        error('activity:KVATiming','KVA 時間或換算比例不正確：%s',files.path(r));
    end
    seconds(:,r)=ticks(:,r)/scale;
end
meanSeconds=mean(seconds,2);
if any(~isfinite(meanSeconds)) || any(diff(meanSeconds)<=0)
    error('activity:BoundaryOrder','平均時間必須有限且遞增。');
end
ids=[2 1 3 1 4 1 5 1 6 1 7 1 8 1 2];
events=["phone_open","puff_01","eat_hand","puff_02","drink_mug","puff_03", ...
    "eat_chopsticks","puff_04","drink_bottle","puff_05","eat_spoon","puff_06", ...
    "push_glasses","puff_07","phone_close"];
schema=emptyKeyframes();
boundaries=table(repmat(subject,31,1),repmat(trial,31,1),(1:31)', ...
    ["sync";repelem(events(:),2)],["sync";repmat(["start";"end"],15,1)], ...
    [0;repelem(ids(:),2)],mean(ticks,2),meanSeconds,meanSeconds-meanSeconds(1),NaN(31,1), ...
    repmat(height(files),31,1),repmat({files.path'},31,1),num2cell(ticks,2),num2cell(seconds,2), ...
    repmat({files.rater'},31,1),repmat({files.version'},31,1), ...
    'VariableNames',schema.Properties.VariableNames);
end

function frames = emptyKeyframes()
frames=table('Size',[0 16], ...
    'VariableTypes',{'double','double','double','string','string','double','double','double', ...
    'double','double','double','cell','cell','cell','cell','cell'}, ...
    'VariableNames',{'subject','trial','boundary_index','event','boundary_type','activity_id', ...
    'mean_timestamp','mean_video_s','relative_s','aligned_unix_s','source_count', ...
    'source_files','source_timestamps','source_video_s','rater_ids','rater_versions'});
end

function row = newSummary(subject,trial,name)
row=table(subject,trial,string(name),"","",0,0,NaN,NaN,NaN,0, ...
    NaN,NaN,NaN,NaN,NaN,"error","",false,{[]},{[]}, ...
    'VariableNames',{'subject','trial','workspace_name','csv_source','session_id','kva_count', ...
    'input_rows','peak_row','peak_elapsed_s','peak_unix_s','removed_rows', ...
    'baseline_m_s2','noise_scale_m_s2','threshold_m_s2','peak_m_s2','prominence_m_s2', ...
    'status','message','video_verified','rater_ids','rater_versions'});
row.output_rows=0;
end

function names = sensorAxes()
names=["ax_m_s2","ay_m_s2","az_m_s2","gx_deg_s","gy_deg_s","gz_deg_s"];
end

function data = emptyTrial()
columns=["session_id","sequence","timestamp_unix_s","watch_uptime_s",sensorAxes(),"activity_id"];
data=table('Size',[0 11],'VariableTypes',[{'string'},repmat({'double'},1,10)], ...
    'VariableNames',cellstr(columns));
end

function value = xmlNumber(node,tag)
elements=node.getElementsByTagName(tag);
if elements.getLength~=1, error('activity:XMLField','KVA 須有唯一的 %s。',tag); end
value=str2double(string(elements.item(0).getTextContent));
end
function sensor = readSensor(path)
if ~isfile(path), error('activity:MissingCSV','Missing CSV: %s',path); end
opts = detectImportOptions(path,'VariableNamingRule','preserve');
numericNames = ["sequence","timestamp_unix_s","watch_uptime_s",sensorAxes()];
required = ["session_id",numericNames];
if ~all(ismember(required,string(opts.VariableNames)))
    error('activity:CSVSchema','Missing required sensor columns: %s',path);
end
if any(ismember({'activityId','activity_id'},opts.VariableNames))
    error('activity:AlreadyLabeled','Input already contains an activity label column: %s',path);
end
opts = setvartype(opts,cellstr(numericNames),'double');
opts = setvartype(opts,'session_id','string');
sensor = readtable(path,opts);
sensor = sensor(:,cellstr(required));
if isempty(sensor), error('activity:EmptyCSV','Empty sensor CSV: %s',path); end
values = sensor{:,cellstr(numericNames)};
if any(~isfinite(values),'all') || any(ismissing(sensor.session_id)) || ...
        any(strlength(sensor.session_id)==0) || numel(unique(sensor.session_id))~=1
    error('activity:InvalidSensor','Non-finite values or invalid session IDs: %s',path);
end
if any(diff(sensor.timestamp_unix_s)<=0) || any(diff(sensor.watch_uptime_s)<=0) || ...
        any(diff(sensor.sequence)<=0) || any(mod(sensor.sequence,1)~=0)
    error('activity:SensorOrder','Sensor timestamps, uptime and sequence must strictly increase: %s',path);
end
end

function [peak, metrics] = detect_sync_peak(sensor, options)
%DETECT_SYNC_PEAK First qualifying acceleration peak, without UI or toolboxes.
% Resultant acceleration follows 8-Fall Detection.pdf pp.12-13. Thresholds
% below are project engineering defaults, not a lecture-prescribed algorithm.
% The returned point is a candidate; video synchronization is not verified.
arguments
    sensor table
    options.PeakSearchSeconds (1,1) double {mustBeFinite,mustBeGreaterThan(options.PeakSearchSeconds,0.5)} = 10
    options.MinPeakRise (1,1) double {mustBeFinite,mustBePositive} = 4
    options.MinPeakProminence (1,1) double {mustBeFinite,mustBePositive} = 3
    options.NoiseMultiplier (1,1) double {mustBeFinite,mustBeNonnegative} = 6
end
required = {'timestamp_unix_s','ax_m_s2','ay_m_s2','az_m_s2'};
if ~all(ismember(required,sensor.Properties.VariableNames)) || isempty(sensor)
    error('activity:PeakInput','Nonempty timestamp and three-axis acceleration data required.');
end
raw = sensor{:,required};
if any(~isfinite(raw),'all') || any(diff(raw(:,1))<=0)
    error('activity:PeakInput','Peak detection requires finite data and increasing timestamps.');
end
t = raw(:,1)-raw(1,1);
acc = vecnorm(raw(:,2:4),2,2);
baselineValues = acc(t<=0.5);
if t(end)<0.5 || numel(baselineValues)<3
    error('activity:SyncBaseline','At least three baseline samples covering the initial 0.5 seconds are required.');
end
baseline = median(baselineValues);
noise = 1.4826*median(abs(baselineValues-baseline));
threshold = baseline+max(options.MinPeakRise,options.NoiseMultiplier*noise);
% Scan in original time order. Strict on the left chooses the start of a plateau.
for row = 2:height(sensor)-1
    if t(row)>options.PeakSearchSeconds, break; end
    if t(row)<0.5 || t(row)-0.25<t(1) || t(row)+0.25>t(end) || ...
            acc(row)<threshold || acc(row)<=acc(row-1) || acc(row)<acc(row+1)
        continue
    end
    left = find(t>=t(row)-0.25 & t<t(row));
    right = find(t>t(row) & t<=t(row)+0.25);
    if isempty(left) || isempty(right), continue; end
    prominence = min(acc(row)-min(acc(left)),acc(row)-min(acc(right)));
    if prominence<options.MinPeakProminence, continue; end
    peak = struct('row',row,'signal',"acceleration");
    metrics = struct('baseline_m_s2',baseline,'noise_scale_m_s2',noise, ...
        'threshold_m_s2',threshold,'peak_m_s2',acc(row),'prominence_m_s2',prominence);
    return
end
error('activity:NoSyncPeak', ...
    'No qualifying first peak in 0.5-%.3g s (threshold %.6g m/s^2, prominence %.6g m/s^2).', ...
    options.PeakSearchSeconds,threshold,options.MinPeakProminence);
end
