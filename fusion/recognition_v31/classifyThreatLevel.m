function level = classifyThreatLevel(score)
% classifyThreatLevel
% 根据威胁得分划分威胁等级

    if score < 0.08
        level = '低威胁';

    elseif score < 0.15
        level = '中威胁';

    elseif score < 0.25
        level = '高威胁';

    else
        level = '极高威胁';
    end
end