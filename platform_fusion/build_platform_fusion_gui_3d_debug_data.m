function debugData = build_platform_fusion_gui_3d_debug_data(simConfig)
%BUILD_PLATFORM_FUSION_GUI_3D_DEBUG_DATA 保存GUI同款三维图所需的最小数据。
debugData = empty_debug_data();
if ~isstruct(simConfig)
    return;
end
debugData.refLlaDeg = vector3(field_or(simConfig, ...
    'ref_lla', [39, 116, 0]), [39, 116, 0]);
groundTruth = field_or(simConfig, 'ground_truth_ref', struct());
if ~isstruct(groundTruth) || ...
        ~isfield(groundTruth, 'ownship_traj') || ...
        ~isfield(groundTruth.ownship_traj, 'pos_ecef') || ...
        size(groundTruth.ownship_traj.pos_ecef, 1) ~= 3 || ...
        ~isfield(groundTruth, 'target_traj') || ...
        isempty(groundTruth.target_traj)
    return;
end

targetNumber = numel(groundTruth.target_traj);
frameNumber = size(groundTruth.ownship_traj.pos_ecef, 2);
for targetIndex = 1:targetNumber
    position = field_or(groundTruth.target_traj(targetIndex), ...
        'pos_ecef', zeros(3, 0));
    if size(position, 1) ~= 3
        return;
    end
    frameNumber = min(frameNumber, size(position, 2));
end
if frameNumber <= 0
    return;
end
debugData.dt = scalar_or(simConfig, 'dt', 1);
debugData.tTotal = scalar_or(simConfig, ...
    't_total', frameNumber * debugData.dt);

debugData.ownshipPositionEcef = double( ...
    groundTruth.ownship_traj.pos_ecef(:, 1:frameNumber));
debugData.targetPositionEcef = nan(3, frameNumber, targetNumber);
for targetIndex = 1:targetNumber
    debugData.targetPositionEcef(:, :, targetIndex) = double( ...
        groundTruth.target_traj(targetIndex).pos_ecef(:, 1:frameNumber));
end
if isfield(groundTruth, 'timestamps') && ...
        numel(groundTruth.timestamps) >= frameNumber
    debugData.time = double(groundTruth.timestamps(1:frameNumber));
else
    dt = scalar_or(simConfig, 'dt', 1);
    debugData.time = (0:frameNumber - 1) * dt;
end

debugData.targetId = 1:targetNumber;
debugData.targetAffiliation = zeros(1, targetNumber);
debugData.targetModelName = repmat({'目标'}, 1, targetNumber);
debugData.targetMotionModel = repmat({'CV'}, 1, targetNumber);
debugData.targetTrajectoryMode = repmat({''}, 1, targetNumber);
if isfield(groundTruth, 'target_info') && ...
        numel(groundTruth.target_info) >= targetNumber
    for targetIndex = 1:targetNumber
        info = groundTruth.target_info(targetIndex);
        debugData.targetId(targetIndex) = scalar_or( ...
            info, 'id', targetIndex);
        debugData.targetAffiliation(targetIndex) = scalar_or( ...
            info, 'affiliation', 0);
        debugData.targetModelName{targetIndex} = text_or( ...
            info, 'model_name', '目标');
        debugData.targetMotionModel{targetIndex} = text_or( ...
            info, 'motion_model', 'CV');
        debugData.targetTrajectoryMode{targetIndex} = text_or( ...
            info, 'trajectory_mode', '');
    end
end
debugData.relativeBounded = targetNumber > 0 && ...
    all(strcmp(debugData.targetTrajectoryMode, 'relative_bounded'));

groundRadars = field_or(simConfig, 'ground_radars', []);
if isstruct(groundRadars) && ~isempty(groundRadars)
    debugData.groundRadarId = 1:numel(groundRadars);
    debugData.groundRadarLla = nan(numel(groundRadars), 3);
    for radarIndex = 1:numel(groundRadars)
        debugData.groundRadarId(radarIndex) = scalar_or( ...
            groundRadars(radarIndex), 'id', radarIndex);
        debugData.groundRadarLla(radarIndex, :) = vector3( ...
            field_or(groundRadars(radarIndex), ...
            'pos_lla', [NaN, NaN, NaN]), ...
            [NaN, NaN, NaN]);
    end
end
debugData.available = true;
end

function data = empty_debug_data()
data = struct( ...
    'available', false, ...
    'refLlaDeg', [39, 116, 0], ...
    'dt', 1, ...
    'tTotal', 0, ...
    'time', zeros(1, 0), ...
    'ownshipPositionEcef', zeros(3, 0), ...
    'targetId', zeros(1, 0), ...
    'targetAffiliation', zeros(1, 0), ...
    'targetModelName', {cell(1, 0)}, ...
    'targetMotionModel', {cell(1, 0)}, ...
    'targetTrajectoryMode', {cell(1, 0)}, ...
    'targetPositionEcef', zeros(3, 0, 0), ...
    'relativeBounded', false, ...
    'groundRadarId', zeros(1, 0), ...
    'groundRadarLla', zeros(0, 3));
end

function value = vector3(value, defaultValue)
if ~isnumeric(value) || numel(value) ~= 3 || any(~isfinite(value(:)))
    value = defaultValue;
end
value = double(value(:)');
end

function value = scalar_or(data, fieldName, defaultValue)
value = defaultValue;
if isstruct(data) && isfield(data, fieldName) && ...
        isnumeric(data.(fieldName)) && isscalar(data.(fieldName)) && ...
        isfinite(data.(fieldName))
    value = double(data.(fieldName));
end
end

function value = text_or(data, fieldName, defaultValue)
value = defaultValue;
if isstruct(data) && isfield(data, fieldName) && ...
        (ischar(data.(fieldName)) || ...
        (isstring(data.(fieldName)) && isscalar(data.(fieldName))))
    value = char(string(data.(fieldName)));
end
end

function value = field_or(data, fieldName, defaultValue)
value = defaultValue;
if isstruct(data) && isfield(data, fieldName) && ...
        ~isempty(data.(fieldName))
    value = data.(fieldName);
end
end
