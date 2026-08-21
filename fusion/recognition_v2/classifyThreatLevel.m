function level = classifyThreatLevel(score)
% classifyThreatLevel
% 根据威胁得分划分威胁等级

    if score <= 0
        level = '无威胁';

    elseif score <= 0.2
        level = '低威胁';

    elseif score <= 0.4
        level = '中低威胁';

    elseif score <= 0.6
        level = '中威胁';

    elseif score <= 0.8
        level = '中高威胁';

    else
        level = '高威胁';
    end
end
