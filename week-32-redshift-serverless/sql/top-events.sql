select e.eventname as event,
sum(s.qtysold) as tickets,
round(sum(s.pricepaid),0) as revenue_usd
from sales s join event e on e.eventid = s.eventid
group by 1 order by revenue_usd desc limit 10;
