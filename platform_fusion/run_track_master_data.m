function result = run_track_master_data(simResultsPath, options)
%RUN_TRACK_MASTER_DATA_0707 基于 track-master 数据运行 0707 融合流程。
%
% 示例：
%   result = run_track_master_data_0707('..\track-master\sim_results.mat');
%
% options 结构体字段：
%   processingMode         'track_to_track' 或 'measurement_to_track'
%   associationMethod      1=GNN, 2=JPDA, 3=MHT, 4=MDA，默认 1
%   fusionMethod           1=信息加权, 2=CI, 3=联邦信息，默认 2
%   updateMethod           旧版量测-航迹更新方式，默认 2
%   maxFrame               最大处理帧数，默认处理全部帧
%   storeHistory           是否保存航迹历史，默认 false
%   useTruthAttributes     是否把真值属性复制到量测，默认 false
%   includeGroundRadar     是否包含 track-master 地面雷达，默认 false

if nargin < 1 || isempty(simResultsPath)
    simResultsPath = fullfile('..', 'track-master', 'sim_results.mat');
end
if nargin < 2 || isempty(options)
    options = struct();
end

associationMethod = option_value(options, 'associationMethod', 4);
updateMethod = option_value(options, 'updateMethod', 2);
fusionMethod = option_value(options, 'fusionMethod', updateMethod);
processingMode = lower(string(option_value(options, ...
    'processingMode', 'measurement_to_track')));
if processingMode ~= "measurement_to_track"
    error('run_track_master_data:UnsupportedMode', ...
        'fusion uses measurement_to_track mode for native measurement fusion.');
end
maxFrame = option_value(options, 'maxFrame', inf);
storeHistory = option_value(options, 'storeHistory', false);
useTruthAttributes = option_value(options, 'useTruthAttributes', false);
includeGroundRadar = option_value(options, 'includeGroundRadar', false);

loaded = load(simResultsPath);
if isfield(loaded, 'sim_results')
    simResults = loaded.sim_results;
else
    error('run_track_master_data:MissingSimResults', ...
        'The MAT file does not contain sim_results.');
end
if ~isfield(simResults, 'sensor_meas_history')
    error('run_track_master_data:MissingHistory', ...
        'sim_results.sensor_meas_history is required.');
end

sensorHistory = simResults.sensor_meas_history;
groundTruth = simResults.ground_truth;
trackMasterConfig = simResults.sim_config;
refLlaDeg = option_value(options, 'refLlaDeg', trackMasterConfig.ref_lla);

[truthState, truthType, truthSide, truthRcs, ownshipStateHistory, ...
    trackMasterTruthId] = ...
    track_master_truth_to_0707(groundTruth, refLlaDeg);

frameNumber = min([numel(sensorHistory), size(truthState, 3), maxFrame]);
targetNumber = size(truthState, 2);
groundRadarNumber = count_ground_radars(trackMasterConfig, includeGroundRadar);
sensorNumber = 6 + groundRadarNumber;

sensorConfig = configure_sensor_config_for_track_master( ...
    struct(), refLlaDeg, trackMasterConfig, includeGroundRadar);

fusionConfig = build_measurement_fusion_config(options);
localTrackBank = repmat(local_track_template(), 0, 1);
nextLocalTrackId = ones(1, sensorNumber);
fusionTrackBank = repmat(fusion_track_template(sensorNumber, ...
    fusionConfig.windowLength), 0, 1);
nextFusionTrackId = 1;
lowDimMeasurementCache = repmat(native_measurement_template(), 0, 1);

fusedState = nan(6, targetNumber, frameNumber);
fusedCovariance = nan(6, 6, targetNumber, frameNumber);
positionError = nan(targetNumber, frameNumber);
velocityError = nan(targetNumber, frameNumber);
frameRuntime = zeros(1, frameNumber);
timeAxisSecond = zeros(1, frameNumber);
convertedCount = zeros(1, frameNumber);
skippedCount = zeros(1, frameNumber);
sensorDetectionCount = zeros(sensorNumber, frameNumber);
measurementAssociationCountBySensor = zeros(sensorNumber, frameNumber);
measurementMissCountBySensor = zeros(sensorNumber, frameNumber);
trackCount = zeros(1, frameNumber);
confirmedTrackCount = zeros(1, frameNumber);
localTrackReportCount = zeros(1, frameNumber);
auxiliaryUpdateCountBySensor = zeros(sensorNumber, frameNumber);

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
idSwitchCount = 0;
evaluationMaximumDistance = option_value(options, ...
    'evaluationMaximumDistance', 10e3);

for frameIndex = 1:frameNumber
    frameTimer = tic;
    currentTime = frame_time(sensorHistory{frameIndex}, trackMasterConfig, ...
        frameIndex);
    timeAxisSecond(frameIndex) = currentTime;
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

    [measurements, adapterStats] = track_master_measurements_to_0707( ...
        sensorHistory{frameIndex}, context);
    convertedCount(frameIndex) = adapterStats.converted;
    skippedCount(frameIndex) = adapterStats.skipped;
    sensorDetectionCount(:, frameIndex) = adapterStats.sensorCounts(:);
    if processingMode == "measurement_to_track"
        if ~isempty(measurements)
            trueDetectionCount = trueDetectionCount + ...
                sum([measurements.truthId] > 0);
        end
        [fusionTrackBank, nextFusionTrackId, assignedTrackId, ...
            lowDimMeasurementCache] = ...
            update_measurement_fusion_track_bank(fusionTrackBank, ...
            nextFusionTrackId, measurements, currentTime, sensorConfig, ...
            associationMethod, updateMethod, fusionConfig, ...
            lowDimMeasurementCache);
        reportTruthId = extract_measurement_truth_id(measurements);
        measurementSensorId = extract_measurement_sensor_id(measurements);
        assignedMask = assignedTrackId > 0;
        measurementAssociationCountBySensor(:, frameIndex) = ...
            count_measurements_by_sensor(measurementSensorId, assignedMask, ...
            sensorNumber);
        measurementMissCountBySensor(:, frameIndex) = ...
            count_measurements_by_sensor(measurementSensorId, ~assignedMask, ...
            sensorNumber);
    else
        [localTrackBank, nextLocalTrackId, localState, localCovariance, ...
            localSensorId, localTruthId, localTrackId, ...
            localTargetIdentifier, localType, localSide, localRcs, ...
            localQuality, localNumber, ~, auxiliaryUpdateCount] = ...
            update_local_tracks_from_measurements(localTrackBank, ...
            nextLocalTrackId, measurements, currentTime, targetNumber, ...
            sensorConfig);
        trueDetectionCount = trueDetectionCount + sum(localTruthId > 0);
        localTrackReportCount(frameIndex) = localNumber;
        auxiliaryUpdateCountBySensor(:, frameIndex) = ...
            auxiliaryUpdateCount(:);

        [fusionTrackBank, nextFusionTrackId, assignedTrackId] = ...
            update_fusion_track_bank(fusionTrackBank, nextFusionTrackId, ...
            localState, localCovariance, localSensorId, localTrackId, ...
            localType, localSide, localRcs, localTargetIdentifier, ...
            localQuality, currentTime, sensorNumber, associationMethod, ...
            fusionMethod, fusionConfig);
        reportTruthId = localTruthId;
    end

    [mappedState, mappedCovariance, trackTruthId] = ...
        evaluate_fusion_track_bank(fusionTrackBank, ...
        truthState(:, :, frameIndex), evaluationMaximumDistance);
    fusedState(:, :, frameIndex) = mappedState;
    fusedCovariance(:, :, :, frameIndex) = mappedCovariance;

    [correctAssociationCount, wrongAssociationCount, missAssociationCount, ...
        estimatedAssociationCount] = update_association_scores_from_truth_id( ...
        fusionTrackBank, trackTruthId, reportTruthId, assignedTrackId, ...
        correctAssociationCount, wrongAssociationCount, ...
        missAssociationCount, estimatedAssociationCount);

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
        positionError(targetIndex, frameIndex) = norm(stateError(1:3));
        velocityError(targetIndex, frameIndex) = norm(stateError(4:6));
    end

    trackCount(frameIndex) = numel(fusionTrackBank);
    if ~isempty(fusionTrackBank)
        confirmedTrackCount(frameIndex) = sum([fusionTrackBank.confirmed]);
    end
    if storeHistory
        trackHistory{frameIndex} = fusionTrackBank;
        measurementHistory{frameIndex} = measurements;
        localTrackHistory{frameIndex} = localTrackBank;
    end
    frameRuntime(frameIndex) = toc(frameTimer);
end

validPositionError = positionError(~isnan(positionError));
validVelocityError = velocityError(~isnan(velocityError));

result = struct();
if processingMode == "measurement_to_track"
    result.inputLevel = 'track_master_native_measurement';
else
    result.inputLevel = 'track_master_confirmed_local_track';
end
result.simResultsPath = simResultsPath;
result.frameCount = frameNumber;
result.rawFrameCount = frameNumber;
result.sourceFrameIndex = 1:frameNumber;
result.timeAxisSecond = timeAxisSecond;
result.targetNumber = targetNumber;
result.processingMode = char(processingMode);
result.associationMethod = associationMethod;
result.updateMethod = updateMethod;
result.fusionMethod = fusionMethod;
result.refLlaDeg = refLlaDeg;
result.trackMasterConfig = trackMasterConfig;
result.sensorConfig = sensorConfig;
result.fusionConfig = fusionConfig;
result.truthState = truthState(:, :, 1:frameNumber);
result.ownshipStateHistory = ownshipStateHistory(1:frameNumber);
result.truthType = truthType;
result.truthSide = truthSide;
result.truthRcs = truthRcs;
result.fusedState = fusedState;
result.fusedCovariance = fusedCovariance;
result.positionError = positionError;
result.velocityError = velocityError;
result.positionRMSE = sqrt(sum(validPositionError.^2) / ...
    max(numel(validPositionError), 1));
result.velocityRMSE = sqrt(sum(validVelocityError.^2) / ...
    max(numel(validVelocityError), 1));
result.trackCoverageRate = numel(validPositionError) / ...
    max(targetNumber * frameNumber, 1);
result.correctAssociationCount = correctAssociationCount;
result.wrongAssociationCount = wrongAssociationCount;
result.missAssociationCount = missAssociationCount;
result.estimatedAssociationCount = estimatedAssociationCount;
result.trueDetectionCount = trueDetectionCount;
result.idSwitchCount = idSwitchCount;
result.convertedMeasurementCount = sum(convertedCount);
result.skippedMeasurementCount = sum(skippedCount);
result.sensorDetectionCount = sensorDetectionCount;
result.measurementAssociationCountBySensor = ...
    measurementAssociationCountBySensor;
result.measurementAssociationCount = ...
    sum(measurementAssociationCountBySensor, 2)';
result.measurementMissCountBySensor = measurementMissCountBySensor;
result.measurementMissCount = sum(measurementMissCountBySensor, 2)';
result.measurementUpdateCountBySensor = ...
    measurementAssociationCountBySensor;
result.measurementUpdateCount = result.measurementAssociationCount;
result.localTrackReportCount = localTrackReportCount;
result.auxiliaryUpdateCountBySensor = auxiliaryUpdateCountBySensor;
result.auxiliaryUpdateCount = sum(auxiliaryUpdateCountBySensor, 2)';
result.trackCount = trackCount;
result.confirmedTrackCount = confirmedTrackCount;
result.meanFrameRuntimeSecond = mean(frameRuntime);
result.localTrackBank = localTrackBank;
result.fusionTrackBank = fusionTrackBank;
result.trackHistory = trackHistory;
result.measurementHistory = measurementHistory;
result.localTrackHistory = localTrackHistory;

fprintf('\ntrack-master -> fusion finished: mode=%s, frames=%d, targets=%d\n', ...
    result.inputLevel, frameNumber, targetNumber);
fprintf('converted measurements=%d, skipped=%d, associated measurements=%d\n', ...
    result.convertedMeasurementCount, result.skippedMeasurementCount, ...
    sum(result.measurementAssociationCount));
fprintf(['final tracks=%d, confirmed=%d, position RMSE=%.2f m, ', ...
    'coverage=%.2f %%, mean frame=%.5f s\n\n'], ...
    numel(fusionTrackBank), confirmedTrackCount(end), ...
    result.positionRMSE, 100 * result.trackCoverageRate, ...
    result.meanFrameRuntimeSecond);
legacyPrintEnabled = option_value(options, 'legacyPrintEnabled', false);
if legacyPrintEnabled

fprintf('\ntrack-master -> 0707 点迹直融运行完成：%d帧，%d个目标\n', ...
    frameNumber, targetNumber);
fprintf('转换量测：%d，跳过：%d，最终航迹：%d（确认%d）\n', ...
    result.convertedMeasurementCount, result.skippedMeasurementCount, ...
    numel(fusionTrackBank), confirmedTrackCount(end));
fprintf('位置RMSE：%.2f m；覆盖率：%.2f %%；平均单帧耗时：%.5f s\n\n', ...
    result.positionRMSE, 100 * result.trackCoverageRate, ...
    result.meanFrameRuntimeSecond);
end

end

function [truthState, truthType, truthSide, truthRcs, ownshipStateHistory, ...
    trackMasterTruthId] = ...
    track_master_truth_to_0707(groundTruth, refLlaDeg)
% 将 track-master 真值转换为 0707 内部使用的本机相对 ENU 真值。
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

function [measurements, stats] = track_master_measurements_to_0707( ...
    allSensorMeas, context)
% 将一帧 track-master 传感器输出转换为 0707 原生量测结构。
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
config.typeWeight = option_value(options, 'typeWeight', 1.0);
config.sideWeight = option_value(options, 'sideWeight', 0.7);
config.rcsWeight = option_value(options, 'rcsWeight', 0.25);
config.motionWeight = option_value(options, 'motionWeight', 0.5);
config.qualityWeight = option_value(options, 'qualityWeight', 0.3);
config.missPenalty = option_value(options, 'missPenalty', 250);
config.mdaMissingSensorPenalty = option_value(options, ...
    'mdaMissingSensorPenalty', []);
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
config.mdaKinematicOnly = option_value(options, 'mdaKinematicOnly', true);
config.lowDimCacheEnabled = option_value(options, 'lowDimCacheEnabled', true);
config.lowDimCacheMaximumAgeSecond = option_value(options, ...
    'lowDimCacheMaximumAgeSecond', 2.0);
config.lowDimCacheAgeScaleSecond = option_value(options, ...
    'lowDimCacheAgeScaleSecond', 1.0);
config.lowDimCacheMaximumCount = option_value(options, ...
    'lowDimCacheMaximumCount', 200);
end

function value = option_value(options, fieldName, defaultValue)
if isstruct(options) && isfield(options, fieldName) && ...
        ~isempty(options.(fieldName))
    value = options.(fieldName);
else
    value = defaultValue;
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

function truthId = extract_measurement_truth_id(measurements)
if isempty(measurements)
    truthId = zeros(1, 0);
else
    truthId = [measurements.truthId];
end
end

function sensorId = extract_measurement_sensor_id(measurements)
if isempty(measurements)
    sensorId = zeros(1, 0);
else
    sensorId = [measurements.sensorId];
end
end

function count = count_measurements_by_sensor(sensorId, mask, sensorNumber)
count = zeros(sensorNumber, 1);
if isempty(sensorId)
    return;
end
for sensorIndex = 1:sensorNumber
    count(sensorIndex) = sum(sensorId == sensorIndex & mask);
end
end

function [correctCount, wrongCount, missCount, estimatedCount] = ...
    update_association_scores_from_truth_id(trackBank, trackTruthId, ...
    reportTruthId, assignedTrackId, correctCount, wrongCount, missCount, ...
    estimatedCount)
if isempty(reportTruthId)
    return;
end
fusionTrackIdList = [trackBank.trackId];
for reportIndex = 1:numel(reportTruthId)
    truthId = reportTruthId(reportIndex);
    if truthId <= 0
        continue;
    end
    assignedId = assignedTrackId(reportIndex);
    assignedTruthId = 0;
    if assignedId > 0
        bankIndex = find(fusionTrackIdList == assignedId, 1);
        if ~isempty(bankIndex)
            assignedTruthId = trackTruthId(bankIndex);
        end
        estimatedCount = estimatedCount + 1;
    end
    if assignedTruthId == truthId
        correctCount = correctCount + 1;
    elseif assignedId == 0
        missCount = missCount + 1;
    else
        wrongCount = wrongCount + 1;
    end
end
end
