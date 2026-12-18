-- The same question as before. The daily RPU-hour limit has now been reached.
select e.eventname as event,
round(sum(s.pricepaid),0) as revenue_usd
from sales s join event e on e.eventid = s.eventid
group by 1 order by revenue_usd desc limit 10;
