import type { AxiosInstance } from "axios";
import { RaincheckProfile } from "./raincheck-profile";

export type RaincheckProfileWithHooks = RaincheckProfile & {
  loadedHooks: Record<string, (request: Request) => Promise<void>>;
};

export type RaincheckConfig = {
  redisUrl: string;
  axiosInstance?: AxiosInstance;
};
