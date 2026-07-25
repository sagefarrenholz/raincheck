import { createClient } from "redis";
import { describe, test } from "vitest";
import { RAINCHECK_TEST_REDIS_URL } from "./util";

import raincheck from "./../dist/raincheck.lua?raw";

describe("load the fn script", () => {
  test("can load raincheck script", async () => {
    const redis = createClient({
      url: RAINCHECK_TEST_REDIS_URL,
    });

    redis.functionLoad(`#!lua name=mylib \n ${raincheck}`);
  });
});
