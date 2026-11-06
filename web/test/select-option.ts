import { fireEvent, screen } from "@testing-library/react";

export function selectOption(control: HTMLElement, name: string) {
  fireEvent.click(control);
  fireEvent.click(screen.getByRole("option", { name }));
}
