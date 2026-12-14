import { PageActionsMenu } from "./PageActionsMenu";
import type { PageAction } from "./PageActionsMenu";

/** Right edge of every page's top header bar: the page-actions pencil menu,
 *  when the page has actions. Search, the household switcher, the
 *  notification bell and the account menu live in the sidebar. */
export function HeaderActions({ actions = [] }: { actions?: PageAction[] }) {
  return <PageActionsMenu actions={actions} />;
}
