function [session, tracks, identity, frameInfo] = ...
    step_track_master_online(session, allSensorMeas, ...
    ownshipState, currentTime, frameIndex)
%STEP_TRACK_MASTER_ONLINE 处理一帧实时 track-master 量测。
if nargin < 5 || isempty(frameIndex)
    frameIndex = session.frameCount + 1;
end
if currentTime < session.lastTime - 1e-9
    error('step_track_master_online:NonMonotonicTime', ...
        'currentTime must not move backwards within one session.');
end
frameTimer = tic;
ownshipFusion = track_master_ownship_to_fusion( ...
    ownshipState, session.refLlaDeg);
context = struct('refLlaDeg', session.refLlaDeg, ...
    'ownshipPositionEnu', ownshipFusion.positionEnu, ...
    'ownshipVelocityEnu', ownshipFusion.velocityEnu, ...
    'time', currentTime);
[measurements, adapterStats] = track_master_measurements_to_fusion( ...
    allSensorMeas, context);
measurements = apply_measurement_uncertainty_floors( ...
    measurements, session.fusionConfig);
[session.eoirBearingTrackBank, session.nextEoirBearingTrackId, measurements] = ...
    update_eoir_bearing_track_bank(session.eoirBearingTrackBank, ...
    session.nextEoirBearingTrackId, measurements, currentTime, ...
    session.fusionConfig);
if ~isfield(session, 'localTrackBank') || ...
        ~isstruct(session.localTrackBank)
    session.localTrackBank = repmat(platform_local_track_template(), 0, 1);
end
[session.localTrackBank, measurements] = ...
    update_platform_local_track_bank(session.localTrackBank, ...
    measurements, currentTime, session.fusionConfig);

isBearingOnly = reshape(arrayfun(@is_bearing_only_measurement, ...
    measurements), 1, []);
isEoirBearing = reshape(arrayfun(@is_eoir_bearing_measurement, ...
    measurements), 1, []);
radarMeasurementPresent = any(reshape(arrayfun(@is_radar_measurement, ...
    measurements), 1, []));
[primaryMeasurements, primarySourceIndex, jointEoirSourceIndex] = ...
    build_radar_eoir_joint_primary_measurements(measurements, ...
    session.fusionConfig);
jointEoirMask = isEoirBearing & radarMeasurementPresent;
standaloneBearingMask = isBearingOnly & ~isEoirBearing;
standaloneBearingMeasurements = measurements(standaloneBearingMask);
associationEligibleMask = false(1, numel(measurements));
associationEligibleMask(primarySourceIndex) = true;
associationEligibleMask(standaloneBearingMask) = true;
% 未进入任何关联分支的报告属于策略过滤，不应统计为漏关联。
% EOIR 已进入主MDA；此处只保留对未来策略分支的通用统计边界。
policyFilteredMask = ~associationEligibleMask;
assignedTrackId = zeros(1, numel(measurements));
kinematicConfig = session.fusionConfig;
kinematicConfig.countMissThisFrame = ...
    has_kinematic_sensor_sample(allSensorMeas);
kinematicConfig.adsbSampledThisFrame = ...
    has_sensor_sample(allSensorMeas, 'adsb');
kinematicConfig.radarTriggeredEoirActive = any(jointEoirMask);
kinematicConfig.radarTriggeredEoirConfirmationFrame = ...
    radarMeasurementPresent;
kinematicConfig.currentOwnshipPositionEnu = ownshipFusion.positionEnu;
kinematicConfig.currentOwnshipVelocityEnu = ownshipFusion.velocityEnu;
kinematicConfig.sampledSensorMask = sensor_sample_mask(allSensorMeas);
analysisInterval = config_value(session.fusionConfig, ...
    'associationAnalysisDetailIntervalSecond', 1.0);
lastDetailTime = field_or(session, ...
    'lastAssociationAnalysisDetailTime', -inf);
detailCaptureDue = ~isfinite(lastDetailTime) || ...
    currentTime - lastDetailTime >= ...
    analysisInterval - 1e-9;
kinematicConfig.associationAnalysisCaptureDetail = ...
    config_value(session.fusionConfig, 'associationAnalysisEnabled', true) && ...
    detailCaptureDue;

[session.trackBank, session.nextTrackId, primaryAssignedTrackId, ...
    session.lowDimMeasurementCache, kinematicDiagnostic, ...
    session.radarInitiationCache, session.localTrackBank] = ...
    update_measurement_fusion_track_bank(session.trackBank, ...
    session.nextTrackId, primaryMeasurements, currentTime, ...
    session.sensorConfig, session.associationMethod, ...
    session.updateMethod, kinematicConfig, ...
    session.lowDimMeasurementCache, session.radarInitiationCache, ...
    session.localTrackBank);
if isfield(kinematicDiagnostic, 'mda') && ...
        isstruct(kinematicDiagnostic.mda) && ...
        isfield(kinematicDiagnostic.mda, 'captured') && ...
        kinematicDiagnostic.mda.captured
    session.lastAssociationAnalysisDetailTime = currentTime;
end
assignedTrackId(primarySourceIndex) = primaryAssignedTrackId;
for jointIndex = 1:size(jointEoirSourceIndex, 1)
    radarSourceIndex = find(primarySourceIndex == ...
        jointEoirSourceIndex(jointIndex, 1), 1, 'first');
    if ~isempty(radarSourceIndex)
        assignedTrackId(jointEoirSourceIndex(jointIndex, 2)) = ...
            primaryAssignedTrackId(radarSourceIndex);
    end
end

if ~isempty(standaloneBearingMeasurements)
    bearingConfig = session.fusionConfig;
    bearingConfig.lowDimOnlyPass = false;
    bearingConfig.lowDimCacheEnabled = false;
    % 方位类量测只允许唯一候选航迹，使用单量测GNN即可；避免把一个
    % EOIR报告再放入六传感器MDA元组而引入无意义的组合冲突。
    bearingAssociationMethod = 1;
    [session.trackBank, session.nextTrackId, bearingAssignedTrackId, ~, ...
        bearingDiagnostic, session.radarInitiationCache, ...
        session.localTrackBank] = ...
        update_measurement_fusion_track_bank(session.trackBank, ...
        session.nextTrackId, standaloneBearingMeasurements, currentTime, ...
        session.sensorConfig, bearingAssociationMethod, ...
        session.updateMethod, bearingConfig, ...
        repmat(native_measurement_template(), 0, 1), ...
        session.radarInitiationCache, session.localTrackBank);
    assignedTrackId(standaloneBearingMask) = bearingAssignedTrackId;
else
    bearingDiagnostic = empty_frame_association_diagnostic(session.sensorNumber);
end
[tracks, identity] = fusion_tracks_to_track_master( ...
    session.trackBank, ownshipFusion, session.refLlaDeg, currentTime);

assignedMask = assignedTrackId > 0;
associationBySensor = count_by_sensor(adapterStats.sensorId, ...
    assignedMask, session.sensorNumber);
missBySensor = count_by_sensor(adapterStats.sensorId, ...
    ~assignedMask & associationEligibleMask, session.sensorNumber);
policyFilteredBySensor = count_by_sensor(adapterStats.sensorId, ...
    policyFilteredMask, session.sensorNumber);
runtimeSecond = toc(frameTimer);

frameInfo = struct();
frameInfo.frameIndex = frameIndex;
frameInfo.timeSecond = currentTime;
frameInfo.runtimeSecond = runtimeSecond;
frameInfo.convertedCount = adapterStats.converted;
frameInfo.skippedCount = adapterStats.skipped;
frameInfo.convertedCountBySensor = adapterStats.sensorCounts;
frameInfo.associationCountBySensor = associationBySensor;
frameInfo.missCountBySensor = missBySensor;
frameInfo.policyFilteredCountBySensor = policyFilteredBySensor;
frameInfo.rawTruthId = adapterStats.rawTruthId;
frameInfo.measurementSensorId = adapterStats.sensorId;
frameInfo.measurementLocalTrackId = adapterStats.localTrackId;
frameInfo.assignedTrackId = assignedTrackId;
frameInfo.measurementAssociationEligible = associationEligibleMask;
frameInfo.measurementPolicyFiltered = policyFilteredMask;
[frameInfo.measurementCandidateCount, frameInfo.measurementBestCost, ...
    frameInfo.measurementSecondBestCost, frameInfo.measurementSelectedCost, ...
    frameInfo.measurementGateCandidateTrackId, ...
    frameInfo.measurementGateCandidateCost] = ...
    merge_input_association_diagnostics(numel(measurements), ...
    primarySourceIndex, kinematicDiagnostic, find(standaloneBearingMask), ...
    bearingDiagnostic);
[frameInfo.measurementLocalTrackPointCount, ...
    frameInfo.measurementLocalTrackWindowPointCount, ...
    frameInfo.measurementLocalTrackInstantCost, ...
    frameInfo.measurementLocalTrackWindowCost, ...
    frameInfo.measurementLocalTrackFinalCost, ...
    frameInfo.measurementLocalTrackDecision] = ...
    merge_input_window_diagnostics(numel(measurements), ...
    primarySourceIndex, kinematicDiagnostic, ...
    find(standaloneBearingMask), bearingDiagnostic);
frameInfo.trackCount = numel(session.trackBank);
frameInfo.confirmedTrackCount = sum([session.trackBank.confirmed]);
frameInfo.lowDimCacheCount = numel(session.lowDimMeasurementCache);
frameInfo.radarInitiationCacheCount = numel(session.radarInitiationCache);
frameInfo.eoirBearingTrackCount = numel(session.eoirBearingTrackBank);
frameInfo.localTrackWindowCount = numel(session.localTrackBank);
frameInfo.kinematicSensorSampled = kinematicConfig.countMissThisFrame;
frameInfo.radarTriggeredEoirInputCount = sum(jointEoirMask);
frameInfo.radarTriggeredEoirAssociatedCount = sum( ...
    isEoirBearing & assignedTrackId > 0);
frameInfo.associationDiagnostic = combine_association_diagnostic( ...
    kinematicDiagnostic, bearingDiagnostic, session.sensorNumber);
frameInfo.mdaDiagnostic = attach_mda_truth_diagnostics( ...
    field_or(kinematicDiagnostic, 'mda', empty_mda_diagnostic()), ...
    allSensorMeas);

session.lastTime = currentTime;
session.frameCount = session.frameCount + 1;
session.convertedCountBySensor = session.convertedCountBySensor + ...
    adapterStats.sensorCounts;
session.associationCountBySensor = session.associationCountBySensor + ...
    associationBySensor;
session.missCountBySensor = session.missCountBySensor + missBySensor;
session.skippedMeasurementCount = session.skippedMeasurementCount + ...
    adapterStats.skipped;
session.frameRuntimeSecond(end + 1) = runtimeSecond;
session.trackCount(end + 1) = numel(session.trackBank);
session.confirmedTrackCount(end + 1) = ...
    sum([session.trackBank.confirmed]);
if session.storeHistory
    session.trackHistory{end + 1} = tracks;
    session.frameDiagnostics{end + 1} = frameInfo;
end
if ~isfield(session, 'platformAnalysisSession') || ...
        ~isstruct(session.platformAnalysisSession)
    analysisSettings = platform_fusion_analysis_settings();
    session.platformAnalysisSession = ...
        init_platform_fusion_analysis_session( ...
        analysisSettings, session.simConfig);
end
[session.platformAnalysisSession, ~] = ...
    step_platform_fusion_analysis_session( ...
    session.platformAnalysisSession, frameInfo, allSensorMeas, ...
    session.simConfig, session.frameDiagnostics, ownshipState, tracks);
end

function [pointCount, windowPointCount, instantCost, windowCost, ...
        finalCost, decision] = merge_input_window_diagnostics( ...
        measurementNumber, primarySourceIndex, primaryDiagnostic, ...
        bearingSourceIndex, bearingDiagnostic)
pointCount = zeros(1, measurementNumber);
windowPointCount = zeros(1, measurementNumber);
instantCost = nan(1, measurementNumber);
windowCost = nan(1, measurementNumber);
finalCost = nan(1, measurementNumber);
decision = repmat({''}, 1, measurementNumber);
[pointCount, windowPointCount, instantCost, windowCost, finalCost, ...
    decision] = assign_window_diagnostics(pointCount, windowPointCount, ...
    instantCost, windowCost, finalCost, decision, primarySourceIndex, ...
    primaryDiagnostic);
[pointCount, windowPointCount, instantCost, windowCost, finalCost, ...
    decision] = assign_window_diagnostics(pointCount, windowPointCount, ...
    instantCost, windowCost, finalCost, decision, bearingSourceIndex, ...
    bearingDiagnostic);
end

function [pointCount, windowPointCount, instantCost, windowCost, ...
        finalCost, decision] = assign_window_diagnostics( ...
        pointCount, windowPointCount, instantCost, windowCost, ...
        finalCost, decision, sourceIndex, diagnostic)
if isempty(sourceIndex) || ~isstruct(diagnostic)
    return;
end
names = {'inputLocalTrackPointCount', ...
    'inputLocalTrackWindowPointCount', ...
    'inputLocalTrackInstantCost', ...
    'inputLocalTrackWindowCost', ...
    'inputLocalTrackFinalCost'};
targets = {pointCount, windowPointCount, instantCost, windowCost, finalCost};
for fieldIndex = 1:numel(names)
    if ~isfield(diagnostic, names{fieldIndex}) || ...
            ~isnumeric(diagnostic.(names{fieldIndex}))
        continue;
    end
    source = diagnostic.(names{fieldIndex});
    count = min(numel(sourceIndex), numel(source));
    indices = sourceIndex(1:count);
    valid = indices >= 1 & ...
        indices <= numel(targets{fieldIndex});
    target = targets{fieldIndex};
    source = source(1:count);
    target(indices(valid)) = source(valid);
    targets{fieldIndex} = target;
end
pointCount = targets{1};
windowPointCount = targets{2};
instantCost = targets{3};
windowCost = targets{4};
finalCost = targets{5};
if isfield(diagnostic, 'inputLocalTrackDecision') && ...
        iscell(diagnostic.inputLocalTrackDecision)
    source = diagnostic.inputLocalTrackDecision;
    count = min(numel(sourceIndex), numel(source));
    for index = 1:count
        if sourceIndex(index) >= 1 && sourceIndex(index) <= numel(decision)
            decision{sourceIndex(index)} = source{index};
        end
    end
end
end

function [candidateCount, bestCost, secondBestCost, selectedCost, ...
        gateCandidateTrackId, gateCandidateCost] = ...
        merge_input_association_diagnostics(measurementNumber, ...
        primarySourceIndex, primaryDiagnostic, bearingSourceIndex, ...
        bearingDiagnostic)
candidateCount = zeros(1, measurementNumber);
bestCost = nan(1, measurementNumber);
secondBestCost = nan(1, measurementNumber);
selectedCost = nan(1, measurementNumber);
gateCandidateTrackId = cell(1, measurementNumber);
gateCandidateCost = cell(1, measurementNumber);
[candidateCount, bestCost, secondBestCost, selectedCost, ...
    gateCandidateTrackId, gateCandidateCost] = ...
    assign_input_association_diagnostic(candidateCount, bestCost, ...
    secondBestCost, selectedCost, gateCandidateTrackId, ...
    gateCandidateCost, primarySourceIndex, primaryDiagnostic);
[candidateCount, bestCost, secondBestCost, selectedCost, ...
    gateCandidateTrackId, gateCandidateCost] = ...
    assign_input_association_diagnostic(candidateCount, bestCost, ...
    secondBestCost, selectedCost, gateCandidateTrackId, ...
    gateCandidateCost, bearingSourceIndex, bearingDiagnostic);
end

function [candidateCount, bestCost, secondBestCost, selectedCost, ...
        gateCandidateTrackId, gateCandidateCost] = ...
        assign_input_association_diagnostic(candidateCount, bestCost, ...
        secondBestCost, selectedCost, gateCandidateTrackId, ...
        gateCandidateCost, sourceIndex, diagnostic)
if isempty(sourceIndex) || ~isstruct(diagnostic)
    return;
end
fieldMap = { ...
    'inputCandidateCount', candidateCount; ...
    'inputBestCost', bestCost; ...
    'inputSecondBestCost', secondBestCost; ...
    'inputSelectedCost', selectedCost};
for fieldIndex = 1:size(fieldMap, 1)
    name = fieldMap{fieldIndex, 1};
    target = fieldMap{fieldIndex, 2};
    if isfield(diagnostic, name)
        source = diagnostic.(name);
        count = min([numel(sourceIndex), numel(source), numel(target)]);
        validIndex = sourceIndex(1:count);
        validMask = validIndex >= 1 & validIndex <= numel(target);
        source = source(1:count);
        target(validIndex(validMask)) = source(validMask);
    end
    switch name
        case 'inputCandidateCount'
            candidateCount = target;
        case 'inputBestCost'
            bestCost = target;
        case 'inputSecondBestCost'
            secondBestCost = target;
        case 'inputSelectedCost'
            selectedCost = target;
    end
end
if isfield(diagnostic, 'inputGateCandidateTrackId')
    source = diagnostic.inputGateCandidateTrackId;
    count = min(numel(sourceIndex), numel(source));
    for index = 1:count
        if sourceIndex(index) >= 1 && sourceIndex(index) <= ...
                numel(gateCandidateTrackId)
            gateCandidateTrackId{sourceIndex(index)} = source{index};
        end
    end
end
if isfield(diagnostic, 'inputGateCandidateCost')
    source = diagnostic.inputGateCandidateCost;
    count = min(numel(sourceIndex), numel(source));
    for index = 1:count
        if sourceIndex(index) >= 1 && sourceIndex(index) <= ...
                numel(gateCandidateCost)
            gateCandidateCost{sourceIndex(index)} = source{index};
        end
    end
end
end

function diagnostic = empty_mda_diagnostic()
diagnostic = struct('captured', false, 'candidatePairCount', 0, ...
    'clusterCount', 0, 'maximumTrackClusterSize', 0, ...
    'maximumMeasurementClusterSize', 0, ...
    'clusters', repmat(struct(), 0, 1));
end

function diagnostic = attach_mda_truth_diagnostics(diagnostic, allSensorMeas)
% 真值仅在在线关联完成后附加到诊断副本，不能进入波门、代价或MDA求解。
if ~isstruct(diagnostic) || ~isfield(diagnostic, 'clusters') || ...
        isempty(diagnostic.clusters)
    return;
end
for clusterIndex = 1:numel(diagnostic.clusters)
    cluster = diagnostic.clusters(clusterIndex);
    measurementNumber = numel(field_or(cluster, ...
        'measurementIndex', zeros(1, 0)));
    truthId = zeros(1, measurementNumber);
    reportIndex = diagnostic_row(cluster, ...
        'measurementSourceSensorReportIndex', measurementNumber);
    detectionIndex = diagnostic_row(cluster, ...
        'measurementSourceDetectionIndex', measurementNumber);
    measurementTime = diagnostic_row(cluster, ...
        'measurementTime', measurementNumber);
    for measurementIndex = 1:measurementNumber
        truthId(measurementIndex) = raw_detection_truth_id( ...
            allSensorMeas, reportIndex(measurementIndex), ...
            detectionIndex(measurementIndex), ...
            measurementTime(measurementIndex));
    end
    diagnostic.clusters(clusterIndex).measurementTruthId = truthId;
end
end

function value = diagnostic_row(data, fieldName, count)
value = zeros(1, count);
if ~isstruct(data) || ~isfield(data, fieldName) || ...
        ~isnumeric(data.(fieldName))
    return;
end
source = double(data.(fieldName)(:))';
copyCount = min(count, numel(source));
value(1:copyCount) = source(1:copyCount);
end

function truthId = raw_detection_truth_id(allSensorMeas, reportIndex, ...
        detectionIndex, measurementTime)
truthId = 0;
if ~isstruct(allSensorMeas) || ~isscalar(reportIndex) || ...
        ~isscalar(detectionIndex) || reportIndex < 1 || ...
        detectionIndex < 1 || reportIndex ~= round(reportIndex) || ...
        detectionIndex ~= round(detectionIndex) || ...
        reportIndex > numel(allSensorMeas)
    return;
end
report = allSensorMeas(reportIndex);
if ~isfield(report, 'time') || ~isnumeric(report.time) || ...
        ~isscalar(report.time) || ~isfinite(report.time) || ...
        ~isfinite(measurementTime) || ...
        abs(double(report.time) - measurementTime) > 1e-9
    return;
end
if ~isfield(report, 'detections') || ...
        ~isstruct(report.detections) || ...
        detectionIndex > numel(report.detections)
    return;
end
detection = report.detections(detectionIndex);
if isfield(detection, 'target_id_true') && ...
        isnumeric(detection.target_id_true) && ...
        isscalar(detection.target_id_true) && ...
        isfinite(detection.target_id_true) && ...
        detection.target_id_true > 0
    truthId = double(detection.target_id_true);
end
end

function value = field_or(data, fieldName, defaultValue)
value = defaultValue;
if isstruct(data) && isfield(data, fieldName) && ...
        ~isempty(data.(fieldName))
    value = data.(fieldName);
end
end

function diagnostic = empty_frame_association_diagnostic(sensorNumber)
diagnostic = struct( ...
    'inputCountBySensor', zeros(1, sensorNumber), ...
    'gatedCandidateCountBySensor', zeros(1, sensorNumber), ...
    'associatedCountBySensor', zeros(1, sensorNumber), ...
    'directAssignedCountBySensor', zeros(1, sensorNumber), ...
    'initiatedCountBySensor', zeros(1, sensorNumber), ...
    'nearExistingSuppressedCountBySensor', zeros(1, sensorNumber), ...
    'gateRejectedCountBySensor', zeros(1, sensorNumber), ...
    'mdaRejectedCountBySensor', zeros(1, sensorNumber), ...
    'localTrackMatchCandidateCountBySensor', zeros(1, sensorNumber), ...
    'localTrackSwitchPenaltyCountBySensor', zeros(1, sensorNumber), ...
    'localTrackHardRejectCountBySensor', zeros(1, sensorNumber), ...
    'localTrackOwnershipRejectCountBySensor', zeros(1, sensorNumber));
end

function combined = combine_association_diagnostic(first, second, sensorNumber)
combined = empty_frame_association_diagnostic(sensorNumber);
fields = fieldnames(combined);
for index = 1:numel(fields)
    name = fields{index};
    firstValue = diagnostic_value(first, name, sensorNumber);
    secondValue = diagnostic_value(second, name, sensorNumber);
    combined.(name) = firstValue + secondValue;
end
end

function value = diagnostic_value(diagnostic, fieldName, sensorNumber)
value = zeros(1, sensorNumber);
if ~isstruct(diagnostic) || ~isfield(diagnostic, fieldName)
    return;
end
candidate = diagnostic.(fieldName);
if isnumeric(candidate) && numel(candidate) == sensorNumber && ...
        all(isfinite(candidate(:)))
    value = candidate(:)';
end
end

function measurements = apply_measurement_uncertainty_floors( ...
    measurements, config)
if isempty(measurements) || ~isfield(config, 'radarRangeRateSigmaFloor')
    return;
end

sigmaFloor = config.radarRangeRateSigmaFloor;
if ~isfinite(sigmaFloor) || sigmaFloor <= 0
    return;
end
for index = 1:numel(measurements)
    if strcmp(measurements(index).kind, 'radar4d') && ...
            size(measurements(index).R, 1) >= 4
        measurements(index).R(4, 4) = max( ...
            measurements(index).R(4, 4), sigmaFloor^2);
    end
end
end

function [primaryMeasurements, primarySourceIndex, jointSourceIndex] = ...
        build_radar_eoir_joint_primary_measurements(measurements, config)
% EOIR保持纯bearing2d语义，可在MDA中独占一个已经由全位置量测建立的
% 平台航迹；纯角度量测仍不能进入平台航迹起始。
isBearingOnly = reshape(arrayfun(@is_bearing_only_measurement, ...
    measurements), 1, []);
isEoirBearing = reshape(arrayfun(@is_eoir_bearing_measurement, ...
    measurements), 1, []);
radarPresent = any(reshape(arrayfun(@is_radar_measurement, ...
    measurements), 1, []));
if config_value(config, 'eoirStandaloneMdaEnabled', true)
    primarySourceIndex = find(~isBearingOnly | isEoirBearing);
else
    primarySourceIndex = find(~isBearingOnly | ...
        (isEoirBearing & radarPresent));
end
primaryMeasurements = measurements(primarySourceIndex);
if ~isempty(primaryMeasurements) && ...
        ~isfield(primaryMeasurements, 'jointEoirFused')
    [primaryMeasurements.jointEoirFused] = deal(false);
end
jointSourceIndex = zeros(0, 2);
end

function tf = is_bearing_only_measurement(measurement)
tf = any(strcmp(measurement.kind, {'bearing2d', 'azimuth1d'}));
end

function tf = is_eoir_bearing_measurement(measurement)
tf = measurement.sensorId == 2 && strcmp(measurement.kind, 'bearing2d');
end

function tf = is_radar_measurement(measurement)
tf = measurement.sensorId == 1 && strcmp(measurement.kind, 'radar4d');
end

function value = config_value(config, fieldName, defaultValue)
if isstruct(config) && isfield(config, fieldName) && ...
        ~isempty(config.(fieldName))
    value = config.(fieldName);
else
    value = defaultValue;
end
end

function measurements = inflate_bearing_measurement_covariance( ...
        measurements, config)
inflation = config_value(config, ...
    'bearingAdmissionCovarianceInflation', 1);
if ~isfinite(inflation) || inflation < 1
    inflation = 1;
end
for index = 1:numel(measurements)
    measurements(index).R = measurements(index).R * inflation;
end
end

function count = count_by_sensor(sensorId, mask, sensorNumber)
count = zeros(1, sensorNumber);
for sensorIndex = 1:sensorNumber
    count(sensorIndex) = sum(sensorId == sensorIndex & mask);
end
end

function tf = has_kinematic_sensor_sample(allSensorMeas)
% 仅在能形成三维运动学约束的传感器实际采样时才计一次漏失。
tf = false;
if ~isstruct(allSensorMeas)
    return;
end
for index = 1:numel(allSensorMeas)
    if ~isfield(allSensorMeas(index), 'updated') || ...
            ~isscalar(allSensorMeas(index).updated) || ...
            ~logical(allSensorMeas(index).updated) || ...
            ~isfield(allSensorMeas(index), 'sensor_type')
        continue;
    end
    sensorType = lower(char(allSensorMeas(index).sensor_type));
    if any(strcmp(sensorType, {'radar', 'iff', 'tcas', 'adsb'}))
        tf = true;
        return;
    end
end
end

function tf = has_sensor_sample(allSensorMeas, requestedType)
tf = false;
if ~isstruct(allSensorMeas)
    return;
end
for index = 1:numel(allSensorMeas)
    if ~isfield(allSensorMeas(index), 'updated') || ...
            ~isscalar(allSensorMeas(index).updated) || ...
            ~logical(allSensorMeas(index).updated) || ...
            ~isfield(allSensorMeas(index), 'sensor_type')
        continue;
    end
    if strcmpi(char(allSensorMeas(index).sensor_type), requestedType)
        tf = true;
        return;
    end
end
end

function mask = sensor_sample_mask(allSensorMeas)
mask = false(1, 6);
if ~isstruct(allSensorMeas)
    return;
end
names = {'radar', 'eoir', 'esm', 'iff', 'tcas', 'adsb'};
for index = 1:numel(allSensorMeas)
    if ~isfield(allSensorMeas(index), 'updated') || ...
            ~isscalar(allSensorMeas(index).updated) || ...
            ~logical(allSensorMeas(index).updated) || ...
            ~isfield(allSensorMeas(index), 'sensor_type')
        continue;
    end
    sensorIndex = find(strcmpi(names, ...
        char(allSensorMeas(index).sensor_type)), 1, 'first');
    if ~isempty(sensorIndex)
        mask(sensorIndex) = true;
    end
end
end
