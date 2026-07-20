function due = sensor_is_due(sensorConfig, sensorId, currentTime)
if ~sensorConfig.enabled(sensorId)
    due = false;
    return;
end
period = sensorConfig.updatePeriodSecond(sensorId);
if ~isfinite(period) || period <= 0
    due = false;
    return;
end
elapsedTime = currentTime - sensorConfig.updatePhaseSecond(sensorId);
due = elapsedTime >= -1e-9 && ...
    abs(elapsedTime / period - round(elapsedTime / period)) < 1e-8;
end
