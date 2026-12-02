-- Hour-of-day dimension (UTC).
select
    h                       as hour_key,
    format('%02d:00', h)    as hour_label,
    case
        when h between 0 and 5   then 'night'
        when h between 6 and 11  then 'morning'
        when h between 12 and 17 then 'afternoon'
        else 'evening'
    end                     as part_of_day
from unnest(generate_array(0, 23)) as h
