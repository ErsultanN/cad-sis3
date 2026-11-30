"""Unit tests for the inline Lambda consumer in templates/data.yaml (no AWS, no extra packages)."""
import json, os, re, sys, textwrap, types, unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

class FakeClientError(Exception):
    def __init__(self, code):
        self.response = {"Error": {"Code": code}}

class FakeDdb:
    def __init__(self): self.items = {}; self.fail_with = None
    def put_item(self, TableName, Item, ConditionExpression):
        if self.fail_with: raise FakeClientError(self.fail_with)
        key = Item["orderId"]["S"]
        if key in self.items: raise FakeClientError("ConditionalCheckFailedException")
        self.items[key] = Item

def load_handler(ddb):
    src = open(os.path.join(ROOT, "templates", "data.yaml")).read()
    m = re.search(r"ZipFile: \|\n(.*?)\n\n  QueueMapping:", src, re.S)
    code = textwrap.dedent(m.group(1))
    boto3 = types.ModuleType("boto3"); boto3.client = lambda name: ddb
    botocore = types.ModuleType("botocore"); exc = types.ModuleType("botocore.exceptions"); exc.ClientError = FakeClientError
    sys.modules.update({"boto3": boto3, "botocore": botocore, "botocore.exceptions": exc})
    os.environ["TABLE_NAME"] = "t"
    ns = {}; exec(code, ns); return ns["handler"]

def rec(mid, body): return {"messageId": mid, "body": json.dumps(body)}

class ConsumerTests(unittest.TestCase):
    def setUp(self):
        self.ddb = FakeDdb(); self.handler = load_handler(self.ddb)

    def test_new_order_is_saved(self):
        out = self.handler({"Records": [rec("1", {"orderId": "a"})]}, None)
        self.assertEqual(out, {"batchItemFailures": []}); self.assertIn("a", self.ddb.items)

    def test_duplicate_is_success_and_not_written_twice(self):
        out = self.handler({"Records": [rec("1", {"orderId": "a"}), rec("2", {"orderId": "a"})]}, None)
        self.assertEqual(out, {"batchItemFailures": []}); self.assertEqual(len(self.ddb.items), 1)

    def test_poison_message_is_reported_and_good_one_is_kept(self):
        out = self.handler({"Records": [rec("1", {"orderId": "a"}), rec("2", {"orderId": "b", "poison": True})]}, None)
        self.assertEqual(out, {"batchItemFailures": [{"itemIdentifier": "2"}]}); self.assertNotIn("b", self.ddb.items)

    def test_missing_order_id_is_reported(self):
        out = self.handler({"Records": [rec("1", {"item": "book"})]}, None)
        self.assertEqual(out, {"batchItemFailures": [{"itemIdentifier": "1"}]})

    def test_other_aws_error_is_reported(self):
        self.ddb.fail_with = "ProvisionedThroughputExceededException"
        out = self.handler({"Records": [rec("1", {"orderId": "a"})]}, None)
        self.assertEqual(out, {"batchItemFailures": [{"itemIdentifier": "1"}]})

    def test_emf_metric_line_counts_saved_duplicate_failed(self):
        import io, contextlib
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            self.handler({"Records": [rec("1", {"orderId": "a"}), rec("2", {"orderId": "a"}),
                                      rec("3", {"orderId": "b", "poison": True})]}, None)
        lines = [json.loads(l) for l in buf.getvalue().splitlines()]
        emf = [l for l in lines if "_aws" in l][0]
        self.assertEqual((emf["OrdersSaved"], emf["OrdersDuplicate"], emf["OrdersFailed"]), (1, 1, 1))
        self.assertEqual(emf["_aws"]["CloudWatchMetrics"][0]["Namespace"], "SIS3/Orders")
        self.assertTrue(all("result" in l for l in lines if "_aws" not in l))

if __name__ == "__main__":
    unittest.main()
