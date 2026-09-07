function test_sensor_batch_bindings()
%TEST_SENSOR_BATCH_BINDINGS 验证逐融合航迹发布的传感器批号绑定。
rootDir = fileparts(fileparts(mfilename('fullpath')));
addpath(rootDir, '-begin');
fusionDir = fullfile(fileparts(rootDir), 'fusion');
addpath(fusionDir, '-begin');
recognitionDir = fullfile(fusionDir, 'recognition_v2');
addpath(recognitionDir, '-begin');

internal = fusion_track_template(6, 5);
internal.trackId = 101;
internal.recognitionSourceTrackId([1, 2, 4]) = [17, 32, 8];
internal.recognitionSourceTrackLastTime([1, 2, 4]) = [12.50, 12.48, 12.46];
internal.recognitionSourceTrackBindCount([1, 2, 4]) = [8, 15, 3];
ownship = struct('positionEnu', zeros(3, 1), 'velocityEnu', zeros(3, 1));
[platformTracks, ~] = fusion_tracks_to_track_master( ...
    internal, ownship, [0, 0, 0], 12.50);

bindings = platformTracks.sensor_batch_bindings;
assert(numel(bindings) == 3);
assert(isequal([bindings.sensor_id], [1, 2, 4]));
assert(isequal([bindings.sensor_batch_id], [17, 32, 8]));
assert(isequal([bindings.platform_fusion_batch_id], [101, 101, 101]));
assert(strcmp(bindings(1).sensor_name, 'radar'));
assert(strcmp(bindings(2).sensor_name, 'eoir'));
assert(bindings(1).association_count == 8);

track = platformTracks;
detection = struct( ...
    'local_track_id', {99, 17}, ...
    'attributes', { ...
        struct('type', 2, 'friendfoe', 2, 'military', 2, 'interClass', 1), ...
        struct('type', 1, 'friendfoe', 1, 'military', 1, 'interClass', 1)});
preprocessed = struct('onboard_meas', struct( ...
    'sensor_type', 'radar', 'updated', true, 'detections', detection));
sensorData = build_recognition_input_v2(track, preprocessed, struct());
radarIndex = find(strcmp({sensorData.name}, 'Radar'), 1);
assert(sensorData(radarIndex).is_current);
assert(sensorData(radarIndex).type == 1);
assert(sensorData(radarIndex).friendfoe == 1);

identity = run_identification(track, preprocessed, struct('reset_tracks', true));
assert(identity.id == track.id);
assert(identity.recognition_sensorData_v2(radarIndex).type == 1);

fprintf('TEST_SENSOR_BATCH_BINDINGS_OK\n');
end
