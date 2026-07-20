%1.函数输入
function result = run_track_master_data_0708(simResultsPath, options)
%RUN_TRACK_MASTER_DATA_0708 基于 track-master 数据运行 0708 融合流程。
%
% 示例：
%   result = run_track_master_data_0708('sim_results.mat');
%
% options 结构体字段：
%   maxFrame               最大处理帧数，默认处理全部帧
%   storeHistory           是否保存航迹历史，默认 false
%   useTruthAttributes     是否把真值属性复制到量测，默认 false
%   includeGroundRadar     是否包含 track-master 地面雷达，0708 默认 false
%
% 流程边界：
%   track-master 量测先在传感器侧维护为确认局部航迹；
%   融合中心对确认局部航迹执行 MDA 关联和信息加权融合。

if nargin < 1 || isempty(simResultsPath)
    simResultsPath = fullfile('..', 'track-master', 'sim_results.mat');
end
if nargin < 2 || isempty(options)
    options = struct();
end

maxFrame = option_value(options, 'maxFrame', inf);
storeHistory = option_value(options, 'storeHistory', false);
useTruthAttributes = option_value(options, 'useTruthAttributes', false);
includeGroundRadar = option_value(options, 'includeGroundRadar', false);
processingPeriodSecond = option_value(options, 'processingPeriodSecond', 0);

loaded = load(simResultsPath);
if isfield(loaded, 'sim_results')
    simResults = loaded.sim_results;
else
    error('run_track_master_data_0708:MissingSimResults', ...
        'The MAT file does not contain sim_results.');
end
if ~isfield(simResults, 'sensor_meas_history')
    error('run_track_master_data_0708:MissingHistory', ...
        'sim_results.sensor_meas_history is required.');
end
%提取track-master的三个核心字段
sensorHistory = simResults.sensor_meas_history;%原始量测
groundTruth = simResults.ground_truth;%目标和本机的真值轨迹
trackMasterConfig = simResults.sim_config;%仿真配置警卫高传感器的配置
refLlaDeg = option_value(options, 'refLlaDeg', trackMasterConfig.ref_lla);
%真值转换--track-master 里面真值主要是 ECEF 坐标，而 0708 内部用的是本机相对 ENU 坐标
[truthState, truthType, truthSide, truthRcs, ownshipStateHistory, ...
    trackMasterTruthId] = ...
    track_master_truth_to_0708(groundTruth, refLlaDeg);
%truthState每个目标每帧的 6 维真值状态
%ownshipStateHistory本机每帧位置和速度
%trackMasterTruthIdtrack-master 目标 ID 映射，用于评估
rawFrameNumber = min([numel(sensorHistory), size(truthState, 3), maxFrame]);
sourceFrameIndex = select_processing_frames(sensorHistory, trackMasterConfig, ...
    rawFrameNumber, processingPeriodSecond);
frameNumber = numel(sourceFrameIndex);
timeAxisSecond = zeros(1, frameNumber);
for outputFrameIndex = 1:frameNumber
    originalFrameIndex = sourceFrameIndex(outputFrameIndex);
    timeAxisSecond(outputFrameIndex) = frame_time( ...
        sensorHistory{originalFrameIndex}, trackMasterConfig, ...
        originalFrameIndex);
end
targetNumber = size(truthState, 2);
groundRadarNumber = count_ground_radars(trackMasterConfig, includeGroundRadar);
sensorNumber = 6 + groundRadarNumber;

%根据 track-master 的配置建立 0708 内部传感器配置
sensorConfig = configure_sensor_config_for_track_master( ...
    struct(), refLlaDeg, trackMasterConfig, includeGroundRadar);

fusionConfig = build_measurement_fusion_config(options);
localTrackBank = repmat(local_track_template(), 0, 1);%传感器侧局部航迹库
nextLocalTrackId = ones(1, sensorNumber);
fusionTrackBank = repmat(fusion_track_template(sensorNumber, ...
    fusionConfig.windowLength), 0, 1);%融合中心全局航迹库
nextFusionTrackId = 1;

fusedState = nan(6, targetNumber, frameNumber);
fusedCovariance = nan(6, 6, targetNumber, frameNumber);
positionError = nan(targetNumber, frameNumber);
velocityError = nan(targetNumber, frameNumber);
frameRuntime = zeros(1, frameNumber);
convertedCount = zeros(1, frameNumber);
skippedCount = zeros(1, frameNumber);
sensorDetectionCount = zeros(sensorNumber, frameNumber);
trackCount = zeros(1, frameNumber);
confirmedTrackCount = zeros(1, frameNumber);
localTrackReportCount = zeros(1, frameNumber);
auxiliaryReportCountBySensor = zeros(sensorNumber, frameNumber);
auxiliaryCostSupportCountBySensor = zeros(sensorNumber, frameNumber);

if storeHistory
    trackHistory = cell(1, frameNumber);
    measurementHistory = cell(1, frameNumber);
    localTrackHistory = cell(1, frameNumber);
else
    trackHistory = {};
    measurementHistory = {};
    localTrackHistory = {};
end

correctAssociationCount = 0;
wrongAssociationCount = 0;
missAssociationCount = 0;
estimatedAssociationCount = 0;
trueDetectionCount = 0;
frameTrueAssociationCount = zeros(1, frameNumber);
frameEstimatedAssociationCount = zeros(1, frameNumber);
frameCorrectAssociationCount = zeros(1, frameNumber);
frameWrongAssociationCount = zeros(1, frameNumber);
frameMissAssociationCount = zeros(1, frameNumber);
associationDetailHistory = cell(1, frameNumber);
idSwitchCount = 0;
evaluationMaximumDistance = option_value(options, ...
    'evaluationMaximumDistance', 10e3);


%6.主循环：逐帧处理
for outputFrameIndex = 1:frameNumber
    frameIndex = sourceFrameIndex(outputFrameIndex);
    frameTimer = tic;
    %6.1读取当前帧时间
    currentTime = timeAxisSecond(outputFrameIndex);
    %6.2更新传感器位置
    sensorConfig = update_track_master_sensor_positions(sensorConfig, ...
        ownshipStateHistory(frameIndex));
    context = struct('refLlaDeg', refLlaDeg, ...
        'ownshipState', ownshipStateHistory(frameIndex), ...
        'groundTruth', groundTruth, 'stepIndex', frameIndex, ...
        'trackMasterTruthId', trackMasterTruthId, ...
        'sensorNumber', sensorNumber, ...
        'groundRadarTrackMasterId', sensorConfig.trackMasterGroundRadarId, ...
        'includeGroundRadar', includeGroundRadar, ...
        'useTruthAttributes', useTruthAttributes, ...
        'targetIdentifierFromTruth', false);
    %%6.3.逐帧读取 track-master 原始量测
    %转换 track-master 原始量测这个函数把 track-master 的检测转换成 0708 统一量测格式。
    [measurements, adapterStats] = track_master_measurements_to_0708( ...
        sensorHistory{frameIndex}, context);
    convertedCount(outputFrameIndex) = adapterStats.converted;
    skippedCount(outputFrameIndex) = adapterStats.skipped;
    sensorDetectionCount(:, outputFrameIndex) = adapterStats.sensorCounts(:);
    %%6.4 传感器侧维护局部航迹
    % 传感器侧只维护本传感器能独立形成的确认局部航迹。
    % 光电/ESM/IFF 等不能独立形成六维航迹的量测作为辅助上报送融合中心。
    [localTrackBank, nextLocalTrackId, localState, localCovariance, ...
        localSensorId, localTruthId, localTrackId, ...
        localTargetIdentifier, localType, localSide, localRcs, ...
        localQuality, localNumber, ~, auxiliaryMeasurements, ...
        auxiliaryReportCount] = ...
        update_local_tracks_from_measurements(localTrackBank, ...
        nextLocalTrackId, measurements, currentTime, targetNumber, ...
        sensorConfig);
    trueDetectionCount = trueDetectionCount + sum(localTruthId > 0);
    localTrackReportCount(outputFrameIndex) = localNumber;
    auxiliaryReportCountBySensor(:, outputFrameIndex) = ...
        auxiliaryReportCount(:);


    %%6.5 融合中心做 MDA 航迹关联和融合
    [fusionTrackBank, nextFusionTrackId, assignedTrackId, ...
        auxiliaryCostSupportCount] = ...
        update_fusion_track_bank(fusionTrackBank, nextFusionTrackId, ...
        localState, localCovariance, localSensorId, localTrackId, ...
        localType, localSide, localRcs, localTargetIdentifier, ...
        localQuality, currentTime, sensorNumber, fusionConfig, ...
        auxiliaryMeasurements, sensorConfig);
    auxiliaryCostSupportCountBySensor(:, outputFrameIndex) = ...
        auxiliaryCostSupportCount(:);
    reportTruthId = localTruthId;

    %%6.6 把融合航迹映射到真值目标
    [mappedState, mappedCovariance, trackTruthId] = ...
        evaluate_fusion_track_bank(fusionTrackBank, ...
        truthState(:, :, frameIndex), evaluationMaximumDistance);
    fusedState(:, :, outputFrameIndex) = mappedState;
    fusedCovariance(:, :, :, outputFrameIndex) = mappedCovariance;

    [frameAssociationScore, associationDetailHistory{outputFrameIndex}] = ...
        score_frame_association_from_truth_id(fusionTrackBank, trackTruthId, ...
        reportTruthId, assignedTrackId, localSensorId, localTrackId);
    frameTrueAssociationCount(outputFrameIndex) = ...
        frameAssociationScore.trueCount;
    frameEstimatedAssociationCount(outputFrameIndex) = ...
        frameAssociationScore.estimatedCount;
    frameCorrectAssociationCount(outputFrameIndex) = ...
        frameAssociationScore.correctCount;
    frameWrongAssociationCount(outputFrameIndex) = ...
        frameAssociationScore.wrongCount;
    frameMissAssociationCount(outputFrameIndex) = ...
        frameAssociationScore.missCount;
    correctAssociationCount = correctAssociationCount + ...
        frameAssociationScore.correctCount;
    wrongAssociationCount = wrongAssociationCount + ...
        frameAssociationScore.wrongCount;
    missAssociationCount = missAssociationCount + ...
        frameAssociationScore.missCount;
    estimatedAssociationCount = estimatedAssociationCount + ...
        frameAssociationScore.estimatedCount;
    %%6.7 计算误差
    for trackIndex = 1:numel(fusionTrackBank)
        currentTruthId = trackTruthId(trackIndex);
        if ~fusionTrackBank(trackIndex).confirmed || currentTruthId == 0
            continue;
        end
        previousTruthId = fusionTrackBank(trackIndex).lastEvaluationTruthId;
        if previousTruthId > 0 && previousTruthId ~= currentTruthId
            idSwitchCount = idSwitchCount + 1;
        end
        fusionTrackBank(trackIndex).lastEvaluationTruthId = currentTruthId;
    end

    for targetIndex = 1:targetNumber
        if isnan(mappedState(1, targetIndex))
            continue;
        end
        stateError = mappedState(:, targetIndex) - ...
            truthState(:, targetIndex, frameIndex);
        positionError(targetIndex, outputFrameIndex) = norm(stateError(1:3));
        velocityError(targetIndex, outputFrameIndex) = norm(stateError(4:6));
    end

    trackCount(outputFrameIndex) = numel(fusionTrackBank);
    if ~isempty(fusionTrackBank)
        confirmedTrackCount(outputFrameIndex) = sum([fusionTrackBank.confirmed]);
    end
    if storeHistory
        trackHistory{outputFrameIndex} = fusionTrackBank;
        measurementHistory{outputFrameIndex} = measurements;
        localTrackHistory{outputFrameIndex} = localTrackBank;
    end
    frameRuntime(outputFrameIndex) = toc(frameTimer);
end

validPositionError = positionError(~isnan(positionError));
validVelocityError = velocityError(~isnan(velocityError));
%% 7. 输出 result 结构体
% result 集中保存本次 track-master 数据适配、局部航迹生成、融合航迹关联和误差评估结果。
result = struct();

% 当前融合输入层级：track-master 原始量测先形成确认局部航迹，再送入融合中心。
result.inputLevel = 'track_master_confirmed_local_track';
% 本次读取的 track-master 仿真结果文件路径。
result.simResultsPath = simResultsPath;

% 实际参与处理的仿真帧数。
result.frameCount = frameNumber;

% 原始 track-master 数据中的总可用帧数，抽帧处理时通常大于 frameCount。
result.rawFrameCount = rawFrameNumber;

% 本次实际处理的原始帧号；1 s 抽帧时通常为 [10, 20, 30, ...]。
result.sourceFrameIndex = sourceFrameIndex;

% 本次实际处理帧对应的真实仿真时刻，单位为 s。
result.timeAxisSecond = timeAxisSecond;

% 仿真场景中的真实目标数量。
result.targetNumber = targetNumber;

% ENU 坐标转换使用的参考经纬高，单位通常为 [deg, deg, m]。
result.refLlaDeg = refLlaDeg;

% track-master 原始仿真配置，包括步长、参考点和传感器配置等。
result.trackMasterConfig = trackMasterConfig;

% 适配到 0708 内部格式后的传感器配置。
result.sensorConfig = sensorConfig;

% 融合中心使用的门限、惩罚项、窗口长度和航迹管理参数。
result.fusionConfig = fusionConfig;

% 目标真值六维状态，维度为 [x, y, z, vx, vy, vz]，坐标为本机相对 ENU。
result.truthState = truthState(:, :, sourceFrameIndex);

% 本机每一帧的位置、速度和经纬高历史。
result.ownshipStateHistory = ownshipStateHistory(sourceFrameIndex);

% 每个真实目标的类型属性。
result.truthType = truthType;

% 每个真实目标的敌我/阵营属性。
result.truthSide = truthSide;

% 每个真实目标的雷达散射截面积属性。
result.truthRcs = truthRcs;

% 融合中心输出的目标六维融合航迹状态。
result.fusedState = fusedState;

% 融合航迹六维状态协方差。
result.fusedCovariance = fusedCovariance;

% 每个目标每一帧的三维位置误差范数，单位为 m。
result.positionError = positionError;

% 每个目标每一帧的三维速度误差范数，单位为 m/s。
result.velocityError = velocityError;

% 全部有效融合航迹点的总体位置 RMSE，单位为 m。
result.positionRMSE = sqrt(sum(validPositionError.^2) / ...
    max(numel(validPositionError), 1));

% 全部有效融合航迹点的总体速度 RMSE，单位为 m/s。
result.velocityRMSE = sqrt(sum(validVelocityError.^2) / ...
    max(numel(validVelocityError), 1));

% 融合航迹覆盖率：有有效融合状态的目标帧数 / 总目标帧数。
result.trackCoverageRate = numel(validPositionError) / ...
    max(targetNumber * frameNumber, 1);

% 基于仿真真值统计的正确关联次数，仅用于离线评估。
result.correctAssociationCount = correctAssociationCount;

% 基于仿真真值统计的错误关联次数，仅用于离线评估。
result.wrongAssociationCount = wrongAssociationCount;

% 基于仿真真值统计的漏关联次数，仅用于离线评估。
result.missAssociationCount = missAssociationCount;

% 融合中心实际给出的关联分配次数。
result.estimatedAssociationCount = estimatedAssociationCount;

% 带有真实目标编号的局部航迹报告总数，仅用于仿真评估统计。
result.trueDetectionCount = trueDetectionCount;

% 每帧带有真实目标编号的局部航迹报告数量，仅用于仿真评估统计。
result.frameTrueAssociationCount = frameTrueAssociationCount;

% 每帧融合中心实际给出的关联分配数量。
result.frameEstimatedAssociationCount = frameEstimatedAssociationCount;

% 每帧正确关联数量。
result.frameCorrectAssociationCount = frameCorrectAssociationCount;

% 每帧错误关联数量。
result.frameWrongAssociationCount = frameWrongAssociationCount;

% 每帧漏关联数量。
result.frameMissAssociationCount = frameMissAssociationCount;

% 每帧正确关联百分比，单位为 %。
result.frameCorrectAssociationPercent = 100 * ...
    frameCorrectAssociationCount ./ max(frameTrueAssociationCount, 1);

% 每帧错误关联百分比，单位为 %。
result.frameWrongAssociationPercent = 100 * ...
    frameWrongAssociationCount ./ max(frameEstimatedAssociationCount, 1);

% 每帧漏关联百分比，单位为 %。
result.frameMissAssociationPercent = 100 * ...
    frameMissAssociationCount ./ max(frameTrueAssociationCount, 1);

% 从第一帧累计到当前帧的关联正确率，单位为 %。
% 口径与总关联正确率一致：累计正确关联次数 / 累计有真值编号的局部航迹报告总数。
cumulativeTrueAssociationCount = cumsum(frameTrueAssociationCount);
result.cumulativeAssociationCorrectPercent = 100 * ...
    cumsum(frameCorrectAssociationCount) ./ ...
    max(cumulativeTrueAssociationCount, 1);

% 每帧关联统计表。
result.associationFrameSummary = table((1:frameNumber)', ...
    timeAxisSecond(:), frameTrueAssociationCount(:), ...
    frameEstimatedAssociationCount(:), frameCorrectAssociationCount(:), ...
    frameWrongAssociationCount(:), frameMissAssociationCount(:), ...
    result.frameCorrectAssociationPercent(:), ...
    result.frameWrongAssociationPercent(:), ...
    result.frameMissAssociationPercent(:), ...
    result.cumulativeAssociationCorrectPercent(:), ...
    'VariableNames', {'frameIndex', 'timeSecond', 'trueReportCount', ...
    'assignedCount', 'correctCount', 'wrongCount', 'missCount', ...
    'correctPercent', 'wrongPercent', 'missPercent', ...
    'cumulativeCorrectPercent'});

% 每帧逐条局部航迹关联明细。每个 cell 是一张表：
% localReportIndex/sensorId/localTrackId/truthId/assignedTrackId/
% assignedTruthId/status。
result.associationDetailHistory = associationDetailHistory;

% 融合航迹在评估映射中对应真值目标发生切换的次数。
result.idSwitchCount = idSwitchCount;

% 成功转换为 0708 内部量测格式的 track-master 检测总数。
result.convertedMeasurementCount = sum(convertedCount);

% 因传感器类型不支持、字段缺失或数据无效而跳过的检测总数。
result.skippedMeasurementCount = sum(skippedCount);

% 各传感器每帧成功转换的检测数量，维度为 [sensorNumber, frameNumber]。
result.sensorDetectionCount = sensorDetectionCount;

% 每帧上报到融合中心的确认局部航迹数量。
result.localTrackReportCount = localTrackReportCount;

% 各传感器每帧上报到融合中心的辅助量测数量。
result.auxiliaryReportCountBySensor = auxiliaryReportCountBySensor;

% 各传感器累计上报到融合中心的辅助量测数量。
result.auxiliaryReportCount = sum(auxiliaryReportCountBySensor, 2)';

% 各传感器每帧参与融合中心关联代价修正的辅助量测数量。
result.auxiliaryCostSupportCountBySensor = ...
    auxiliaryCostSupportCountBySensor;

% 各传感器累计参与融合中心关联代价修正的辅助量测数量。
result.auxiliaryCostSupportCount = ...
    sum(auxiliaryCostSupportCountBySensor, 2)';

% 每帧融合航迹库中的航迹总数。
result.trackCount = trackCount;

% 每帧融合航迹库中的确认航迹数量。
result.confirmedTrackCount = confirmedTrackCount;

% 平均每帧处理耗时，单位为 s。
result.meanFrameRuntimeSecond = mean(frameRuntime);

% 仿真结束时的传感器侧局部航迹库。
result.localTrackBank = localTrackBank;

% 仿真结束时的融合中心全局航迹库。
result.fusionTrackBank = fusionTrackBank;

% 若 storeHistory=true，保存每一帧融合中心全局航迹库历史；否则为空。
result.trackHistory = trackHistory;

% 若 storeHistory=true，保存每一帧转换后的 0708 内部量测历史；否则为空。
result.measurementHistory = measurementHistory;

% 若 storeHistory=true，保存每一帧传感器侧局部航迹库历史；否则为空。
result.localTrackHistory = localTrackHistory;

fprintf('\ntrack-master -> 0708 finished: input=%s, frames=%d, targets=%d\n', ...
    result.inputLevel, frameNumber, targetNumber);
fprintf('converted measurements=%d, skipped=%d, local reports=%d\n', ...
    result.convertedMeasurementCount, result.skippedMeasurementCount, ...
    sum(localTrackReportCount));
fprintf(['final tracks=%d, confirmed=%d, position RMSE=%.2f m, ', ...
    'coverage=%.2f %%, mean frame=%.5f s\n\n'], ...
    numel(fusionTrackBank), confirmedTrackCount(end), ...
    result.positionRMSE, 100 * result.trackCoverageRate, ...
    result.meanFrameRuntimeSecond);
legacyPrintEnabled = option_value(options, 'legacyPrintEnabled', false);
if legacyPrintEnabled

fprintf('\ntrack-master -> 0708 航迹融合运行完成：%d帧，%d个目标\n', ...
    frameNumber, targetNumber);
fprintf('转换量测：%d，跳过：%d，最终航迹：%d（确认%d）\n', ...
    result.convertedMeasurementCount, result.skippedMeasurementCount, ...
    numel(fusionTrackBank), confirmedTrackCount(end));
fprintf('位置RMSE：%.2f m；覆盖率：%.2f %%；平均单帧耗时：%.5f s\n\n', ...
    result.positionRMSE, 100 * result.trackCoverageRate, ...
    result.meanFrameRuntimeSecond);
end

end
%%  track-master 真值转换为 0708 内部使用的本机相对 ENU 真值。
function [truthState, truthType, truthSide, truthRcs, ownshipStateHistory, ...
    trackMasterTruthId] = ...
    track_master_truth_to_0708(groundTruth, refLlaDeg)

targetNumber = groundTruth.n_targets;
frameNumber = size(groundTruth.ownship_traj.pos_ecef, 2);
truthState = nan(6, targetNumber, frameNumber);
truthType = zeros(1, targetNumber);
truthSide = -ones(1, targetNumber);
truthRcs = nan(1, targetNumber);
trackMasterTruthId = 1:targetNumber;
ownshipStateHistory = repmat(struct('positionEnu', zeros(3, 1), ...
    'velocityEnu', zeros(3, 1), 'positionLlaDeg', zeros(1, 3)), ...
    1, frameNumber);

rotation = ecef_to_enu_rotation(refLlaDeg);
for frameIndex = 1:frameNumber
    ownshipPositionEnu = ecef_to_enu( ...
        groundTruth.ownship_traj.pos_ecef(:, frameIndex), refLlaDeg);
    ownshipVelocityEnu = rotation * ...
        groundTruth.ownship_traj.vel_ecef(:, frameIndex);
    ownshipStateHistory(frameIndex).positionEnu = ownshipPositionEnu(:);
    ownshipStateHistory(frameIndex).velocityEnu = ownshipVelocityEnu(:);
    if isfield(groundTruth.ownship_traj, 'pos_lla')
        ownshipStateHistory(frameIndex).positionLlaDeg = ...
            groundTruth.ownship_traj.pos_lla(:, frameIndex)';
    end

    for targetIndex = 1:targetNumber
        targetPositionEnu = ecef_to_enu( ...
            groundTruth.target_traj(targetIndex).pos_ecef(:, frameIndex), ...
            refLlaDeg);
        targetVelocityEnu = rotation * ...
            groundTruth.target_traj(targetIndex).vel_ecef(:, frameIndex);
        truthState(:, targetIndex, frameIndex) = ...
            [targetPositionEnu(:) - ownshipPositionEnu(:); ...
             targetVelocityEnu(:) - ownshipVelocityEnu(:)];
    end
end

for targetIndex = 1:targetNumber
    info = groundTruth.target_info(targetIndex);
    if isfield(info, 'id') && ~isempty(info.id)
        trackMasterTruthId(targetIndex) = info.id;
    end
    if isfield(info, 'type_code')
        truthType(targetIndex) = info.type_code;
    end
    if isfield(info, 'affiliation')
        truthSide(targetIndex) = info.affiliation;
    end
    if isfield(info, 'rcs')
        truthRcs(targetIndex) = info.rcs;
    end
end
end

%将一帧 track-master 传感器输出转换为 0708 原生量测结构。
function [measurements, stats] = track_master_measurements_to_0708( ...
    allSensorMeas, context)

template = native_measurement_template();
measurements = repmat(template, 0, 1);
sensorNumber = get_field_or_default(context, 'sensorNumber', 6);
stats = struct('totalDetections', 0, 'converted', 0, 'skipped', 0, ...
    'unsupported', 0, 'invalid', 0, 'sensorCounts', zeros(1, sensorNumber));

if nargin < 2 || isempty(context)
    context = struct();
end
if isempty(allSensorMeas)
    return;
end

for sensorIndex = 1:numel(allSensorMeas)
    sensorMeas = allSensorMeas(sensorIndex);
    if should_ignore_track_master_sensor(sensorMeas, context)
        continue;
    end
    if ~isfield(sensorMeas, 'n_detections') || sensorMeas.n_detections <= 0
        continue;
    end
    if ~isfield(sensorMeas, 'detections') || isempty(sensorMeas.detections)
        continue;
    end

    for detectionIndex = 1:sensorMeas.n_detections
        stats.totalDetections = stats.totalDetections + 1;
        detection = sensorMeas.detections(detectionIndex);
        [measurement, accepted, reason] = convert_track_master_detection( ...
            sensorMeas, detection, context, template);
        if accepted
            measurements(end + 1, 1) = measurement; %#ok<AGROW>
            stats.converted = stats.converted + 1;
            stats.sensorCounts(measurement.sensorId) = ...
                stats.sensorCounts(measurement.sensorId) + 1;
        else
            stats.skipped = stats.skipped + 1;
            if strcmp(reason, 'unsupported')
                stats.unsupported = stats.unsupported + 1;
            else
                stats.invalid = stats.invalid + 1;
            end
        end
    end
end
end

function ignored = should_ignore_track_master_sensor(sensorMeas, context)
sensorType = lower(string(get_field_or_default(sensorMeas, ...
    'sensor_type', '')));
includeGroundRadar = get_field_or_default(context, ...
    'includeGroundRadar', false);
ignored = sensorType == "ground_radar" && ~includeGroundRadar;
end

function [measurement, accepted, reason] = convert_track_master_detection( ...
    sensorMeas, detection, context, template)
measurement = template;
accepted = false;
reason = '';

[sensorId, supportedSensor] = map_track_master_sensor(sensorMeas, context);
if ~supportedSensor
    reason = 'unsupported';
    return;
end

measurement.sensorId = sensorId;
measurement.time = get_field_or_default(sensorMeas, 'time', 0);
rawTruthId = get_field_or_default(detection, 'target_id_true', 0);
measurement.truthId = map_track_master_truth_id(rawTruthId, context);
measurement.quality = default_measurement_quality(sensorId);

attributes = get_field_or_default(detection, 'attributes', struct());
measurement = apply_track_master_attributes(measurement, attributes, context);

measType = get_field_or_default(detection, 'meas_type', '');
value = get_field_or_default(detection, 'meas_value', []);
covariance = get_field_or_default(detection, 'meas_cov', []);
value = value(:);

switch lower(measType)
    case 'range_az_el_rdot'
        if numel(value) < 4
            reason = 'invalid';
            return;
        end
        measurement.kind = 'radar4d';
        measurement.z = value(1:4);
        measurement.R = regularize_measurement_covariance(covariance, 4, ...
            [50, 0.5 * pi / 180, 0.8 * pi / 180, 5].^2);
        measurement.angleIndex = [2, 3];
        if isfield(attributes, 'rcs_meas')
            measurement.rcsValue = attributes.rcs_meas;
        end

    case 'az_el'
        if numel(value) < 2
            reason = 'invalid';
            return;
        end
        measurement.kind = 'bearing2d';
        measurement.z = value(1:2);
        measurement.R = regularize_measurement_covariance(covariance, 2, ...
            [0.1 * pi / 180, 0.1 * pi / 180].^2);
        measurement.angleIndex = [1, 2];

    case 'az_el_emitter'
        if numel(value) < 2
            reason = 'invalid';
            return;
        end
        measurement.kind = 'bearing2d';
        measurement.z = value(1:2);
        measurement.R = regularize_measurement_covariance(covariance, 2, ...
            [2.0 * pi / 180, 5.0 * pi / 180].^2);
        measurement.angleIndex = [1, 2];

    case 'range_az_identity'
        if numel(value) < 2
            reason = 'invalid';
            return;
        end
        measurement.kind = 'range_azimuth2d';
        measurement.z = value(1:2);
        measurement.R = regularize_measurement_covariance(covariance, 2, ...
            [100, 3.0 * pi / 180].^2);
        measurement.angleIndex = 2;
        if isfield(attributes, 'identity_code')
            measurement.sideValue = attributes.identity_code;
        end

    case 'range_alt_bearing'
        if numel(value) < 3
            reason = 'invalid';
            return;
        end
        [measurement.z, measurement.R] = tcas_to_range_az_el( ...
            value, covariance);
        measurement.kind = 'range_az_el3d';
        measurement.angleIndex = [2, 3];

    case 'pos_vel_alt'
        if numel(value) < 6
            reason = 'invalid';
            return;
        end
        [measurement, accepted] = convert_track_master_adsb( ...
            measurement, value, covariance, attributes, context);
        if ~accepted
            reason = 'invalid';
            return;
        end

    otherwise
        reason = 'unsupported';
        return;
end

if isfield(context, 'useTruthAttributes') && context.useTruthAttributes
    measurement = apply_truth_attributes(measurement, context);
end
accepted = true;
end

function [sensorId, supported] = map_track_master_sensor(sensorMeas, context)
supported = true;
sensorType = lower(string(get_field_or_default(sensorMeas, ...
    'sensor_type', '')));
switch sensorType
    case "radar"
        sensorId = 1;
    case "eoir"
        sensorId = 2;
    case "esm"
        sensorId = 3;
    case "iff"
        sensorId = 4;
    case "tcas"
        sensorId = 5;
    case "adsb"
        sensorId = 6;
    case "ground_radar"
        trackMasterId = get_field_or_default(sensorMeas, 'sensor_id', 0);
        groundRadarId = get_field_or_default(context, ...
            'groundRadarTrackMasterId', zeros(1, 0));
        radarIndex = find(groundRadarId == trackMasterId, 1);
        if isempty(radarIndex)
            supported = false;
            sensorId = 0;
        else
            sensorId = 6 + radarIndex;
        end
    otherwise
        supported = false;
        sensorId = 0;
end
end

function quality = default_measurement_quality(sensorId)
qualityTable = [0.90, 0.84, 0.65, 0.88, 0.94, 0.98];
if sensorId > numel(qualityTable)
    quality = 0.88;
else
    quality = qualityTable(max(1, sensorId));
end
end

function truthIndex = map_track_master_truth_id(rawTruthId, context)
truthIndex = 0;
if rawTruthId <= 0
    return;
end
if isfield(context, 'trackMasterTruthId')
    matchIndex = find(context.trackMasterTruthId == rawTruthId, 1);
    if ~isempty(matchIndex)
        truthIndex = matchIndex;
        return;
    end
end
if isfield(context, 'groundTruth') && ...
        isfield(context.groundTruth, 'n_targets') && ...
        rawTruthId <= context.groundTruth.n_targets
    truthIndex = rawTruthId;
end
end

function measurement = apply_track_master_attributes(measurement, ...
    attributes, context)
if isfield(attributes, 'type_code_adsb')
    measurement.typeValue = attributes.type_code_adsb;
end
if isfield(attributes, 'identity_code')
    measurement.sideValue = attributes.identity_code;
end
if isfield(context, 'targetIdentifierFromTruth') && ...
        context.targetIdentifierFromTruth && measurement.truthId > 0
    measurement.targetIdentifier = measurement.truthId;
end
end

function measurement = apply_truth_attributes(measurement, context)
if ~isfield(context, 'groundTruth') || measurement.truthId <= 0
    return;
end
gt = context.groundTruth;
if ~isfield(gt, 'target_info') || measurement.truthId > numel(gt.target_info)
    return;
end
info = gt.target_info(measurement.truthId);
if isfield(info, 'type_code')
    measurement.typeValue = info.type_code;
end
if isfield(info, 'affiliation')
    measurement.sideValue = info.affiliation;
end
if isfield(info, 'rcs')
    measurement.rcsValue = info.rcs;
end
end

function [z, R] = tcas_to_range_az_el(value, covariance)
rangeValue = max(value(1), 1);
relativeAltitude = value(2);
azimuth = value(3);
elevation = asin(max(-0.99, min(0.99, relativeAltitude / rangeValue)));
z = [rangeValue; azimuth; elevation];

fallback = [75, 5 * pi / 180, 3 * pi / 180].^2;
if size(covariance, 1) >= 3 && size(covariance, 2) >= 3
    rangeVariance = max(covariance(1, 1), fallback(1));
    bearingVariance = max(covariance(3, 3), fallback(2));
    altitudeVariance = max(covariance(2, 2), 30^2);
    elevationVariance = altitudeVariance / max(rangeValue^2, 1);
    fallback = [rangeVariance, bearingVariance, elevationVariance];
end
R = diag(fallback);
end

function [measurement, accepted] = convert_track_master_adsb( ...
    measurement, value, covariance, attributes, context)
accepted = true;
identifier = adsb_identifier(attributes);
if identifier > 0
    measurement.targetIdentifier = identifier;
end

if isfield(context, 'ownshipState') && isfield(context, 'refLlaDeg')
    refLlaDeg = context.refLlaDeg;
    targetEcef = lla_to_ecef(value(1:3)');
    targetEnu = ecef_to_enu(targetEcef, refLlaDeg);
    rotation = ecef_to_enu_rotation(refLlaDeg);
    targetVelocityEnu = rotation * value(4:6);
    ownshipPosition = context.ownshipState.positionEnu(:);
    ownshipVelocity = context.ownshipState.velocityEnu(:);

    measurement.kind = 'state6d';
    measurement.z = [targetEnu(:) - ownshipPosition; ...
                     targetVelocityEnu(:) - ownshipVelocity];
    measurement.R = adsb_state_covariance(covariance, value(1), refLlaDeg);
    measurement.angleIndex = zeros(1, 0);
else
    measurement.kind = 'geodetic3d';
    measurement.z = [value(1) * pi / 180; value(2) * pi / 180; value(3)];
    measurement.R = adsb_geodetic_covariance(covariance, value(1));
    measurement.angleIndex = zeros(1, 0);
end
end

function identifier = adsb_identifier(attributes)
identifier = 0;
if isfield(attributes, 'icao_code') && ~isempty(attributes.icao_code)
    identifier = stable_numeric_identifier(attributes.icao_code);
elseif isfield(attributes, 'icao') && ~isempty(attributes.icao)
    identifier = stable_numeric_identifier(attributes.icao);
elseif isfield(attributes, 'callsign') && ~isempty(attributes.callsign)
    identifier = stable_numeric_identifier(attributes.callsign);
end
end

function identifier = stable_numeric_identifier(value)
text = char(string(value));
hash = uint32(2166136261);
for index = 1:numel(text)
    hash = bitxor(hash, uint32(text(index)));
    hash = uint32(mod(uint64(hash) * uint64(16777619), uint64(2^32)));
end
identifier = double(hash);
if identifier <= 0
    identifier = 1;
end
end

function R = adsb_state_covariance(covariance, latitudeDeg, refLlaDeg)
defaultSigma = [50, 50, 80, 20, 20, 20];
R = diag(defaultSigma.^2);
if size(covariance, 1) < 6 || size(covariance, 2) < 6
    return;
end

earthRadius = 6378137;
latScale = earthRadius * pi / 180;
lonScale = earthRadius * cos(latitudeDeg * pi / 180) * pi / 180;
positionCovariance = diag([ ...
    max(covariance(2, 2) * lonScale^2, defaultSigma(1)^2), ...
    max(covariance(1, 1) * latScale^2, defaultSigma(2)^2), ...
    max(covariance(3, 3), defaultSigma(3)^2)]);
velocityCovariance = covariance(4:6, 4:6);
rotation = ecef_to_enu_rotation(refLlaDeg);
velocityCovariance = rotation * velocityCovariance * rotation';
velocityCovariance = velocityCovariance + diag(defaultSigma(4:6).^2);
R = blkdiag(positionCovariance, velocityCovariance);
R = regularize_measurement_covariance(R, 6, defaultSigma.^2);
end

function R = adsb_geodetic_covariance(covariance, latitudeDeg)
earthRadius = 6378137;
defaultHorizontal = 50;
defaultAltitude = 80;
latitudeVariance = (defaultHorizontal / earthRadius)^2;
longitudeVariance = (defaultHorizontal / ...
    (earthRadius * max(cos(latitudeDeg * pi / 180), 0.1)))^2;
altitudeVariance = defaultAltitude^2;
if size(covariance, 1) >= 3 && size(covariance, 2) >= 3
    latitudeVariance = max(covariance(1, 1) * (pi / 180)^2, ...
        latitudeVariance);
    longitudeVariance = max(covariance(2, 2) * (pi / 180)^2, ...
        longitudeVariance);
    altitudeVariance = max(covariance(3, 3), altitudeVariance);
end
R = diag([latitudeVariance, longitudeVariance, altitudeVariance]);
end

function covariance = regularize_measurement_covariance(covariance, ...
    dimension, fallbackDiag)
if isempty(covariance) || size(covariance, 1) < dimension || ...
        size(covariance, 2) < dimension
    covariance = diag(fallbackDiag(:));
else
    covariance = covariance(1:dimension, 1:dimension);
end
covariance = real((covariance + covariance') / 2);
diagonal = diag(covariance);
for index = 1:dimension
    if ~isfinite(diagonal(index)) || diagonal(index) <= 0
        covariance(index, index) = fallbackDiag(index);
    end
end
covariance = covariance + eye(dimension) * 1e-9;
end

function value = get_field_or_default(s, fieldName, defaultValue)
if isstruct(s) && isfield(s, fieldName)
    value = s.(fieldName);
else
    value = defaultValue;
end
end

function enu = ecef_to_enu(ecef, refLlaDeg)
refEcef = lla_to_ecef(refLlaDeg(:)');
rotation = ecef_to_enu_rotation(refLlaDeg);
enu = rotation * (ecef(:) - refEcef(:));
end

function ecef = lla_to_ecef(llaDeg)
semiMajorAxis = 6378137.0;
eccentricitySquared = 6.69437999014e-3;
latitude = llaDeg(1) * pi / 180;
longitude = llaDeg(2) * pi / 180;
altitude = llaDeg(3);
primeVertical = semiMajorAxis / ...
    sqrt(1 - eccentricitySquared * sin(latitude)^2);
ecef = [(primeVertical + altitude) * cos(latitude) * cos(longitude); ...
        (primeVertical + altitude) * cos(latitude) * sin(longitude); ...
        (primeVertical * (1 - eccentricitySquared) + altitude) * ...
            sin(latitude)];
end

function rotation = ecef_to_enu_rotation(refLlaDeg)
latitude = refLlaDeg(1) * pi / 180;
longitude = refLlaDeg(2) * pi / 180;
rotation = [-sin(longitude), cos(longitude), 0; ...
    -sin(latitude) * cos(longitude), ...
    -sin(latitude) * sin(longitude), cos(latitude); ...
    cos(latitude) * cos(longitude), ...
    cos(latitude) * sin(longitude), sin(latitude)];
end

function groundRadarNumber = count_ground_radars(trackMasterConfig, ...
    includeGroundRadar)
groundRadarNumber = 0;
if ~includeGroundRadar
    return;
end
if isfield(trackMasterConfig, 'ground_radars') && ...
        ~isempty(trackMasterConfig.ground_radars)
    groundRadarNumber = numel(trackMasterConfig.ground_radars);
end
end

function sensorConfig = configure_sensor_config_for_track_master( ...
    sensorConfig, refLlaDeg, trackMasterConfig, includeGroundRadar)
sensorConfig.name = {'track-master雷达', 'track-master光电', ...
    'track-master ESM', 'track-master IFF', ...
    'track-master TCAS', 'track-master ADS-B'};
sensorConfig.referenceLatitudeRad = refLlaDeg(1) * pi / 180;
sensorConfig.referenceLongitudeRad = refLlaDeg(2) * pi / 180;
sensorConfig.referenceAltitudeMeter = refLlaDeg(3);
sensorConfig.positionMeter = zeros(3, 6);
sensorConfig.updatePeriodSecond = [1.0, 0.1, 1.0, 0.25, 1.0, 1.0];
sensorConfig.updatePhaseSecond = zeros(1, 6);
sensorConfig.enabled = ones(1, 6);
sensorConfig.localTrackConfirmationHitCount = [3, 2, 2, 1, 1, 1];
sensorConfig.localTrackMinimumEstablishmentSecond = ...
    [2.0, 0.2, 1.0, 0.25, 1.0, 1.0];
sensorConfig.localTrackEarliestReportSecond = ...
    [2.0, 0.2, 1.0, 0.25, 1.0, 1.0];
sensorConfig.localTrackGateThreshold = 18.0;
sensorConfig.localTrackMissPenalty = 20.0;
sensorConfig.localTrackIdentifierBonus = 4.0;
sensorConfig.localTrackMaximumMissCount = [5, 4, 4, 3, 3, 3];
sensorConfig.localTrackProcessNoiseAccelerationMps2 = [8, 10, 12, 6, 10, 5];
sensorConfig.earthRadiusMeter = 6378137;
sensorConfig.bearingInitialRangeMeter = 40e3;
sensorConfig.bearingInitialRangeSigmaMeter = 20e3;
sensorConfig.bearingInitialAltitudeMeter = 10e3;
sensorConfig.trackMasterGroundRadarId = zeros(1, 0);
sensorConfig.trackMasterGroundRadarEnu = zeros(3, 0);

groundRadarNumber = count_ground_radars(trackMasterConfig, ...
    includeGroundRadar);
if groundRadarNumber == 0
    return;
end

extraName = cell(1, groundRadarNumber);
groundRadarEnu = zeros(3, groundRadarNumber);
groundRadarId = zeros(1, groundRadarNumber);
for index = 1:groundRadarNumber
    groundRadar = trackMasterConfig.ground_radars(index);
    extraName{index} = sprintf('track-master ground radar %d', index);
    groundRadarId(index) = groundRadar.id;
    groundRadarEnu(:, index) = ecef_to_enu( ...
        lla_to_ecef(groundRadar.pos_lla), refLlaDeg);
end

sensorConfig.name = [sensorConfig.name, extraName];
sensorConfig.enabled = [sensorConfig.enabled, ones(1, groundRadarNumber)];
sensorConfig.updatePeriodSecond = [sensorConfig.updatePeriodSecond, ...
    ones(1, groundRadarNumber)];
sensorConfig.updatePhaseSecond = [sensorConfig.updatePhaseSecond, ...
    zeros(1, groundRadarNumber)];
sensorConfig.localTrackConfirmationHitCount = ...
    [sensorConfig.localTrackConfirmationHitCount, ...
     3 * ones(1, groundRadarNumber)];
sensorConfig.localTrackMinimumEstablishmentSecond = ...
    [sensorConfig.localTrackMinimumEstablishmentSecond, ...
     2.0 * ones(1, groundRadarNumber)];
sensorConfig.localTrackEarliestReportSecond = ...
    [sensorConfig.localTrackEarliestReportSecond, ...
     2.0 * ones(1, groundRadarNumber)];
sensorConfig.localTrackMaximumMissCount = ...
    [sensorConfig.localTrackMaximumMissCount, ...
     5 * ones(1, groundRadarNumber)];
sensorConfig.localTrackProcessNoiseAccelerationMps2 = ...
    [sensorConfig.localTrackProcessNoiseAccelerationMps2, ...
     8 * ones(1, groundRadarNumber)];
sensorConfig.positionMeter = [sensorConfig.positionMeter, ...
    zeros(3, groundRadarNumber)];
sensorConfig.trackMasterGroundRadarId = groundRadarId;
sensorConfig.trackMasterGroundRadarEnu = groundRadarEnu;
end
%更新传感器位置,因为六个机载传感器跟随本机运动，所以每一帧都需要用本机状态更新传感器参考位置
function sensorConfig = update_track_master_sensor_positions( ...
    sensorConfig, ownshipState)
if ~isfield(sensorConfig, 'trackMasterGroundRadarEnu') || ...
        isempty(sensorConfig.trackMasterGroundRadarEnu)
    return;
end
groundRadarIndex = 7:(6 + size(sensorConfig.trackMasterGroundRadarEnu, 2));
sensorConfig.positionMeter(:, groundRadarIndex) = ...
    sensorConfig.trackMasterGroundRadarEnu - ownshipState.positionEnu(:);
end

function config = build_measurement_fusion_config(options)
config.gateThreshold = option_value(options, 'gateThreshold', 25);
config.auxiliaryGateThreshold = option_value(options, ...
    'auxiliaryGateThreshold', 25);
config.auxiliaryAssociationWeight = option_value(options, ...
    'auxiliaryAssociationWeight', 4);
config.auxiliaryIdentifierConflictPenalty = option_value(options, ...
    'auxiliaryIdentifierConflictPenalty', 50);
config.motionWeight = option_value(options, 'motionWeight', 0.5);
config.missPenalty = option_value(options, 'missPenalty', 20);
config.switchPenalty = option_value(options, 'switchPenalty', 8);
config.windowLength = option_value(options, 'windowLength', 5);
config.maximumMiss = option_value(options, 'maximumMiss', 30);
config.initiationGateThreshold = option_value(options, ...
    'initiationGateThreshold', 16.3);
config.secondaryGateThreshold = option_value(options, ...
    'secondaryGateThreshold', 100);
config.identifierAssociationMaximumDistance = option_value(options, ...
    'identifierAssociationMaximumDistance', 20e3);
config.identifierMergeMaximumDistance = option_value(options, ...
    'identifierMergeMaximumDistance', 1e3);
config.identifierMergeMinimumCommonSource = option_value(options, ...
    'identifierMergeMinimumCommonSource', 2);
config.confirmationHitCount = option_value(options, ...
    'confirmationHitCount', 3);
end

function value = option_value(options, fieldName, defaultValue)
if isstruct(options) && isfield(options, fieldName) && ...
        ~isempty(options.(fieldName))
    value = options.(fieldName);
else
    value = defaultValue;
end
end

function sourceFrameIndex = select_processing_frames(sensorHistory, ...
    trackMasterConfig, rawFrameNumber, processingPeriodSecond)
% 根据处理周期抽取原始帧；processingPeriodSecond<=0 时处理所有原始帧。
if ~isfinite(processingPeriodSecond) || processingPeriodSecond <= 0
    sourceFrameIndex = 1:rawFrameNumber;
    return;
end

sourceFrameIndex = zeros(1, 0);
tolerance = max(1e-8, processingPeriodSecond * 1e-8);
for frameIndex = 1:rawFrameNumber
    currentTime = frame_time(sensorHistory{frameIndex}, trackMasterConfig, ...
        frameIndex);
    periodMultiple = currentTime / processingPeriodSecond;
    if currentTime >= -tolerance && ...
            abs(periodMultiple - round(periodMultiple)) <= tolerance
        sourceFrameIndex(end + 1) = frameIndex; %#ok<AGROW>
    end
end

if isempty(sourceFrameIndex)
    error('run_track_master_data_0708:NoProcessingFrame', ...
        ['No frame matches processingPeriodSecond=%.6g s. ', ...
         'Check sim_results time grid or set processingPeriodSecond=0.'], ...
        processingPeriodSecond);
end
end

function t = frame_time(allSensorMeas, trackMasterConfig, frameIndex)
t = (frameIndex - 1) * option_value(trackMasterConfig, 'dt', 0.1);
if isempty(allSensorMeas)
    return;
end
for index = 1:numel(allSensorMeas)
    if isfield(allSensorMeas(index), 'time') && ...
            isfinite(allSensorMeas(index).time)
        t = allSensorMeas(index).time;
        return;
    end
end
end

function [score, detailTable] = score_frame_association_from_truth_id( ...
    trackBank, trackTruthId, reportTruthId, assignedTrackId, ...
    localSensorId, localTrackId)
reportNumber = numel(reportTruthId);
score = struct('trueCount', 0, 'estimatedCount', 0, ...
    'correctCount', 0, 'wrongCount', 0, 'missCount', 0);
if nargin < 5 || isempty(localSensorId)
    localSensorId = zeros(1, reportNumber);
end
if nargin < 6 || isempty(localTrackId)
    localTrackId = zeros(1, reportNumber);
end
assignedTruthId = zeros(1, reportNumber);
status = strings(reportNumber, 1);
if reportNumber == 0
    detailTable = table(zeros(0, 1), zeros(0, 1), zeros(0, 1), ...
        zeros(0, 1), zeros(0, 1), zeros(0, 1), strings(0, 1), ...
        'VariableNames', {'localReportIndex', 'sensorId', ...
        'localTrackId', 'truthId', 'assignedTrackId', ...
        'assignedTruthId', 'status'});
    return;
end
fusionTrackIdList = [trackBank.trackId];
for reportIndex = 1:numel(reportTruthId)
    truthId = reportTruthId(reportIndex);
    if truthId <= 0
        status(reportIndex) = "ignored_no_truth";
        continue;
    end
    score.trueCount = score.trueCount + 1;
    assignedId = assignedTrackId(reportIndex);
    if assignedId > 0
        bankIndex = find(fusionTrackIdList == assignedId, 1);
        if ~isempty(bankIndex)
            assignedTruthId(reportIndex) = trackTruthId(bankIndex);
        end
        score.estimatedCount = score.estimatedCount + 1;
    end
    if assignedTruthId(reportIndex) == truthId
        score.correctCount = score.correctCount + 1;
        status(reportIndex) = "correct";
    elseif assignedId == 0
        score.missCount = score.missCount + 1;
        status(reportIndex) = "miss";
    else
        score.wrongCount = score.wrongCount + 1;
        status(reportIndex) = "wrong";
    end
end
detailTable = table((1:reportNumber)', localSensorId(:), ...
    localTrackId(:), reportTruthId(:), assignedTrackId(:), ...
    assignedTruthId(:), status, ...
    'VariableNames', {'localReportIndex', 'sensorId', 'localTrackId', ...
    'truthId', 'assignedTrackId', 'assignedTruthId', 'status'});
end
