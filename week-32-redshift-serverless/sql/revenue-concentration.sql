-- Is this a hit-driven business? Share of revenue by event decile.
with ev as (select eventid, sum(pricepaid) rev from sales group by 1),
     r  as (select rev, ntile(10) over (order by rev desc) decile from ev)
select decile,
       round(100.0*sum(rev)/(select sum(rev) from ev),1) as pct_of_revenue
from r group by 1 order by 1;
