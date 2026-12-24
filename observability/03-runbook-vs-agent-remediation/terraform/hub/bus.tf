# Let the spoke put events on this bus.
#
# Forwarding is two permissions, not one, and only the first is obvious. The
# spoke's rule needs events:PutEvents on this bus, and this bus needs a
# resource policy naming the spoke. Without the second half the alarm fires,
# the spoke's rule matches and reports TriggeredRules=1, and the event is
# dropped here -- every metric on the sending side says the forward worked.
#
# Lab 02 left no policy behind when it was torn down, so the chain looked
# complete and the first real alarm went nowhere.

resource "aws_cloudwatch_event_bus_policy" "from_spoke" {
  event_bus_name = "default"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AllowSpokeToForwardAlarms"
      Effect    = "Allow"
      Principal = { AWS = "arn:aws:iam::${var.spoke_account_id}:root" }
      Action    = "events:PutEvents"
      Resource  = "arn:aws:events:${var.region}:${data.aws_caller_identity.current.account_id}:event-bus/default"
    }]
  })
}
